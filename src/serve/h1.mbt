// HTTP/1.1 request/response streaming, informational 1xx, trailers, and
// path/zero-copy file send support.

///|
/// Format an informational `1xx` response head (RFC 9110 §15.2).
fn format_informational(
  status : Int32,
  headers : Array[(String, String)],
) -> String {
  let sb = StringBuilder()
  let phrase = {
    let r = @config.reason(status)
    if r.length() > 0 {
      r
    } else {
      @http1.phrase(status)
    }
  }
  sb.write_string("HTTP/1.1 \{status} \{phrase}\r\n")
  for pair in headers {
    sb.write_string("\{pair.0}: \{pair.1}\r\n")
  }
  sb.write_string("\r\n")
  sb.to_string()
}

///|
/// Drive a moonasgi application over an HTTP/1.1 transport.
async fn dispatch_http1(
  app : @moonasgi.AsgiApp,
  req : @http1.Request,
  inbox : Inbox,
  writer : &@io.Writer,
  link~ : Link = Link::plain(),
  config~ : @config.Config = @config.Config::new(),
) -> Bool {
  let server_headers = config.server_headers
  let header_map = fields_map(req.fields)
  if is_websocket_upgrade(header_map) {
    serve_websocket_raw(app, req, inbox.reader, writer, link~, config~)
    return false
  }
  if is_h2c_upgrade(header_map) && decode_h2c_settings(header_map) is Some(_) {
    writer.write(h2c_upgrade_response)
    return false
  }
  let version = if req.version == "HTTP/1.0" { "1.0" } else { "1.1" }
  let scope = http_scope(
    link,
    config,
    version,
    req.verb,
    req.target,
    fields_pairs(req.fields),
  )
  let remaining = Ref(
    match req.body {
      Sized(n) => n
      _ => 0
    },
  )
  let body_done = Ref(
    match req.body {
      Sized(n) => n == 0
      Chunked => false
      _ => true
    },
  )
  let started = Ref(false)
  let lock = @async.Mutex::Mutex()
  let chunked = Ref(false)
  let ended = Ref(false)
  let settled = @cond_var.Cond()
  let asked = Ref(false)
  let disconnected = Ref(false)
  let cut = Ref(false)
  let receive : @moonasgi.Receive = () => {
    if disconnected.val {
      return @moonasgi.Event::HttpDisconnect
    }
    if body_done.val && asked.val {
      inbox.settle(ended, settled, config.max_head_size)
      disconnected.val = true
      return @moonasgi.Event::HttpDisconnect
    }
    if !asked.val && req.expects && !started.val {
      lock.acquire()
      defer lock.release()
      writer.write(@http1.continue_)
    }
    asked.val = true
    match req.body {
      Sized(_) if !body_done.val => {
        let part = inbox.upto(remaining.val)
        remaining.val = remaining.val - part.length()
        if part.length() == 0 {
          body_done.val = true
          cut.val = true
          disconnected.val = true
          return @moonasgi.Event::HttpDisconnect
        }
        body_done.val = remaining.val == 0
        @moonasgi.Event::HttpRequest(body=part, more_body=!body_done.val)
      }
      Chunked if !body_done.val =>
        match inbox.next_chunk() {
          Some(part) => @moonasgi.Event::HttpRequest(body=part, more_body=true)
          None => {
            body_done.val = true
            @moonasgi.Event::HttpRequest(body=b"", more_body=false)
          }
        }
      _ => @moonasgi.Event::HttpRequest(body=b"", more_body=false)
    }
  }
  let resp_status = Ref(200)
  let resp_headers : Ref[Array[(String, String)]] = Ref([])
  let is_http10 = req.version == "HTTP/1.0"
  let resp_version = if is_http10 { "HTTP/1.0" } else { "HTTP/1.1" }
  let is_head = req.verb == "HEAD"
  let close_delimited = Ref(false)
  let head = fn(extra : String) -> String {
    let sb = StringBuilder()
    sb.write_string(
      "\{resp_version} \{resp_status.val} \{@http1.phrase(resp_status.val)}\r\n",
    )
    let sent : Map[String, Bool] = Map([])
    for pair in resp_headers.val {
      let kl = pair.0.to_lower()
      sent[kl] = true
      if kl != "content-length" && kl != "transfer-encoding" {
        sb.write_string("\{pair.0}: \{pair.1}\r\n")
      }
    }
    for name, value in server_headers {
      let kl = name.to_lower()
      if !sent.contains(kl) &&
        kl != "content-length" &&
        kl != "transfer-encoding" {
        sent[kl] = true
        sb.write_string("\{name}: \{value}\r\n")
      }
    }
    if config.date_header && !sent.contains("date") {
      sb.write_string("date: \{@config.http_date_now()}\r\n")
    }
    if !sent.contains("connection") {
      let will_keep_alive = req.keep_alive && !close_delimited.val
      if !will_keep_alive {
        sb.write_string("connection: close\r\n")
      } else if is_http10 {
        sb.write_string("connection: keep-alive\r\n")
      }
    }
    sb.write_string(extra)
    sb.to_string()
  }
  let trailing = Ref(false)
  let trailers : Array[@header.Header] = []
  let declared = () => {
    for pair in resp_headers.val {
      if pair.0.to_lower() == "content-length" {
        return Some(pair.1)
      }
    }
    None
  }
  let length_of = (sent : Int32) => {
    match (is_head, declared()) {
      (true, Some(length)) => length
      _ => sent.to_string()
    }
  }
  let head_framing = () => {
    match declared() {
      Some(length) => "content-length: \{length}\r\n\r\n"
      None => "transfer-encoding: chunked\r\n\r\n"
    }
  }
  let stream_head = () => {
    started.val = true
    if is_head {
      writer.write(head(head_framing()))
      ended.val = true
    } else if is_http10 {
      close_delimited.val = true
      writer.write(head("\r\n"))
    } else {
      chunked.val = true
      writer.write(head("transfer-encoding: chunked\r\n\r\n"))
    }
  }
  let group : Ref[@async.TaskGroup[Unit]?] = Ref(None)
  let app_done = Ref(false)
  let send : @moonasgi.Send = event => {
    lock.acquire()
    defer lock.release()
    match event {
      HttpResponseStart(status~, headers~, trailers=promised) => {
        resp_status.val = status
        resp_headers.val = headers
        trailing.val = promised && !is_http10 && !is_head
        if group.val is Some(g) {
          g.spawn_bg(no_wait=true, allow_failure=true, () => {
            lock.acquire()
            defer lock.release()
            if !started.val && !app_done.val {
              stream_head() catch {
                _ => ()
              }
            }
          })
        }
      }
      HttpResponseEarlyHint(links~) =>
        if !started.val && !is_http10 && links.length() > 0 {
          writer.write(format_informational(103, links.map(l => ("link", l))))
        }
      HttpResponseInformational(status~, headers~) =>
        if !started.val && !is_http10 && status >= 100 && status <= 199 {
          writer.write(format_informational(status, headers))
        }
      HttpResponsePathSend(path~) => {
        let data = @fs.read_file(path).binary()
        if !started.val {
          started.val = true
          writer.write(
            head("content-length: \{length_of(data.length())}\r\n\r\n"),
          )
          if !is_head {
            writer.write(data)
          }
          ended.val = true
        }
      }
      HttpResponseZeroCopySend(fd=_, offset=_, count=_, more_body~) =>
        if !started.val {
          started.val = true
          writer.write(head("content-length: 0\r\n\r\n"))
          ended.val = !more_body
        }
      HttpResponseTrailers(headers~, more_trailers~) =>
        if chunked.val && trailing.val && !ended.val {
          for h in headers {
            trailers.push(@header.Header::of(h.0, h.1))
          }
          if !more_trailers {
            writer.write(@http1.last_chunk(trailers~))
            ended.val = true
          }
        }
      HttpResponseBody(body~, more_body~) =>
        if !started.val {
          started.val = true
          if !more_body && !trailing.val {
            writer.write(
              head("content-length: \{length_of(body.length())}\r\n\r\n"),
            )
            if !is_head {
              writer.write(body)
            }
            ended.val = true
          } else if is_head {
            writer.write(head(head_framing()))
            ended.val = true
          } else if is_http10 {
            close_delimited.val = true
            writer.write(head("\r\n"))
            writer.write(body)
          } else {
            chunked.val = true
            writer.write(head("transfer-encoding: chunked\r\n\r\n"))
            write_chunk(writer, body)
          }
        } else if chunked.val {
          write_chunk(writer, body)
          if !more_body && !trailing.val {
            writer.write(@http1.last_chunk())
            ended.val = true
          }
        } else if close_delimited.val {
          writer.write(body)
          if !more_body {
            ended.val = true
          }
        }
      _ => ()
    }
    if ended.val {
      settled.broadcast()
    }
  }
  let failed = Ref(false)
  @async.with_task_group(g => {
    group.val = Some(g)
    app(scope, receive, send) catch {
      err => {
        config.logger.log(
          @moonlog.error,
          "exception in ASGI application: " + err.to_string(),
        )
        failed.val = true
      }
    }
    app_done.val = true
  })
  if !started.val {
    if failed.val {
      resp_status.val = 500
      resp_headers.val = []
    }
    writer.write(head("content-length: \{length_of(0)}\r\n\r\n"))
  } else if chunked.val && !ended.val && !failed.val {
    writer.write(@http1.last_chunk())
  }
  config.logger.access_line(
    match link.peer {
      Some(a) => a.to_string()
      None => "-"
    },
    req.verb,
    req.target,
    if is_http10 {
      "1.0"
    } else {
      "1.1"
    },
    resp_status.val,
  )
  req.keep_alive &&
  !close_delimited.val &&
  !(failed.val && started.val) &&
  body_done.val &&
  !cut.val &&
  inbox.refused is None
}
