// HTTP/2 per-stream ASGI task, informational 1xx, trailers, path send,
// and RFC 8441 Extended CONNECT WebSocket detection.

///|
/// One HTTP/2 request stream.
priv struct Exchange {
  id : Int32
  body : @deque.Deque[Bytes]
  mut ended : Bool
  mut gone : Bool
  mut done : Bool
  changed : @cond_var.Cond
}

///|
fn Exchange::new(id : Int32) -> Exchange {
  {
    id,
    body: @deque.Deque([]),
    ended: false,
    gone: false,
    done: false,
    changed: @cond_var.Cond(),
  }
}

///|
fn Exchange::cut(self : Exchange) -> Unit {
  self.gone = true
  self.changed.broadcast()
}

///|
/// Answer one HTTP/2 stream (standard HTTP or RFC 8441 Extended CONNECT WebSocket).
async fn H2::serve(
  self : H2,
  app : @moonasgi.AsgiApp,
  ex : Exchange,
  fields : Array[@header.Header],
) -> Unit {
  if self.config.h2.enable_connect_protocol && is_h2_websocket(fields) {
    self.serve_ws(app, ex, fields)
    return
  }
  let (verb, target) = request_line(fields)
  let scope = field_scope(fields, self.link, self.config, "2")
  let head = verb == "HEAD"
  let delivered = Ref(false)
  let receive : @moonasgi.Receive = () => {
    for ;; {
      if ex.gone {
        return @moonasgi.Event::HttpDisconnect
      }
      if ex.body.pop_front() is Some(part) {
        self.wire.acknowledge(ex.id, part.length()) catch {
          _ => ()
        }
        self.flush() catch {
          _ => ()
        }
        let last = ex.ended && ex.body.is_empty()
        delivered.val = last
        return @moonasgi.Event::HttpRequest(body=part, more_body=!last)
      }
      if ex.ended && !delivered.val {
        delivered.val = true
        return @moonasgi.Event::HttpRequest(body=b"", more_body=false)
      }
      if delivered.val && ex.done {
        return @moonasgi.Event::HttpDisconnect
      }
      ex.changed.wait()
    }
  }
  let status = Ref(0)
  let trailing = Ref(false)
  let trailers : Array[(String, String)] = []
  let complete = () => {
    ex.done = true
    ex.changed.broadcast()
  }
  let send : @moonasgi.Send = event => {
    guard !ex.gone && !ex.done else { return }
    match event {
      HttpResponseEarlyHint(links~) =>
        if status.val == 0 && links.length() > 0 {
          let fields = [@header.Header::of(":status", "103")]
          for link in links {
            fields.push(@header.Header::of("link", link))
          }
          self.wire.headers(ex.id, fields)
          self.flush()
        }
      HttpResponseInformational(status=code, headers~) =>
        if status.val == 0 && code >= 100 && code <= 199 {
          let fields = [@header.Header::of(":status", code.to_string())]
          for h in headers {
            fields.push(@header.Header::of(h.0.to_lower(), h.1))
          }
          self.wire.headers(ex.id, fields)
          self.flush()
        }
      HttpResponseStart(status=code, headers~, trailers=promised) =>
        if status.val == 0 {
          status.val = code
          trailing.val = promised && !head
          self.wire.headers(
            ex.id,
            h2_response_headers(code, headers, self.config),
            end=head,
          )
          self.flush()
          if head {
            complete()
          }
        }
      HttpResponsePathSend(path~) =>
        if status.val != 0 {
          let data = @fs.read_file(path).binary()
          self.write(ex, data, end=!trailing.val)
          if !trailing.val {
            complete()
          }
        }
      HttpResponseZeroCopySend(fd=_, offset=_, count=_, more_body~) =>
        if status.val != 0 && !more_body && !trailing.val {
          self.write(ex, b"", end=true)
          complete()
        }
      HttpResponseBody(body~, more_body~) =>
        if status.val != 0 {
          let last = !more_body && !trailing.val
          self.write(ex, body, end=last)
          if last {
            complete()
          }
        }
      HttpResponseTrailers(headers~, more_trailers~) =>
        if trailing.val {
          trailers.push_iter(headers.iter())
          if !more_trailers {
            self.wire.headers(
              ex.id,
              trailers.map(h => @header.Header::of(h.0.to_lower(), h.1)),
              end=true,
            )
            self.flush()
            complete()
          }
        }
      _ => ()
    }
  }
  let failed = Ref(false)
  app(scope, receive, send) catch {
    err => {
      self.config.logger.log(
        @moonlog.error,
        "exception in ASGI application: " + err.to_string(),
      )
      failed.val = true
    }
  }
  if !ex.gone && !ex.done {
    if status.val == 0 {
      status.val = 500
      self.wire.headers(
        ex.id,
        h2_response_headers(500, [], self.config),
        end=true,
      )
    } else if failed.val {
      self.wire.reset(ex.id, code=@http2.error_internal_error)
    } else {
      self.wire.end(ex.id)
    }
    self.flush()
  }
  complete()
  self.config.logger.access_line(
    match self.link.peer {
      Some(a) => a.to_string()
      None => "-"
    },
    verb,
    target,
    "2",
    status.val,
  )
}

///|
fn request_line(fields : Array[@header.Header]) -> (String, String) {
  let mut verb = "GET"
  let mut target = "/"
  for f in fields {
    let (name, value) = f.ascii()
    if name == ":method" {
      verb = value
    } else if name == ":path" {
      target = value
    }
  }
  (verb, target)
}

///|
fn h2_is_dropped_response_header(name : String) -> Bool {
  name
  is ("connection"
  | "keep-alive"
  | "transfer-encoding"
  | "upgrade"
  | "proxy-connection"
  | "content-length")
}

///|
fn h2_response_headers(
  status : Int32,
  headers : Array[(String, String)],
  config : @config.Config,
) -> Array[@header.Header] {
  let out = [@header.Header::of(":status", status.to_string())]
  let sent : Set[String] = Set([])
  let add = (name : String, value : String) => {
    let lower = name.to_lower()
    if !h2_is_dropped_response_header(lower) {
      sent.insert(lower)
      out.push(@header.Header::of(lower, value))
    }
  }
  for pair in headers {
    add(pair.0, pair.1)
  }
  for name, value in config.server_headers {
    if !sent.contains(name.to_lower()) {
      add(name, value)
    }
  }
  if config.date_header && !sent.contains("date") {
    add("date", @config.http_date_now())
  }
  out
}

///|
fn field_scope(
  headers : Array[@header.Header],
  link : Link,
  config : @config.Config,
  version : String,
) -> @moonasgi.Scope {
  let (verb, target) = request_line(headers)
  let mut authority = ""
  let mut has_host = false
  let pairs : Array[(String, String)] = []
  for h in headers {
    let (name, value) = h.ascii()
    if name == ":authority" {
      authority = value
    } else if name.length() > 0 && name[0] != ':' {
      if name == "host" {
        has_host = true
      }
      pairs.push((name, value))
    }
  }
  if authority.length() > 0 && !has_host {
    pairs.push(("host", authority))
  }
  http_scope(link, config, version, verb, target, pairs)
}
