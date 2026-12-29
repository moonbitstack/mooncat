// HTTP/3 request stream ASGI task, trailers, informational 1xx,
// 0-RTT SafeOnly/StrikeRegister guard, and RFC 9220 WS over H3.

///|
/// One HTTP/3 request stream.
priv struct Exchange {
  id : UInt64
  early : Bool
  incoming : @http3.Incoming
  mut parts : Array[@http3.Part]
  trailers : Array[@header.Header]
  mut gone : Bool
  mut done : Bool
  mut admitted : Bool
  changed : @cond_var.Cond
}

///|
fn Exchange::new(
  id : UInt64,
  h3cfg : @config.H3Config,
  early~ : Bool,
) -> Exchange {
  {
    id,
    early,
    incoming: @http3.Incoming::new(
      limit=h3cfg.max_field_section_size,
      chunk=h3cfg.frame_size,
    ),
    parts: [],
    trailers: [],
    gone: false,
    done: false,
    admitted: false,
    changed: @cond_var.Cond(),
  }
}

///|
fn Exchange::cut(self : Exchange) -> Unit {
  self.gone = true
  self.changed.broadcast()
}

///|
priv enum Piece {
  Head(Array[@header.Header])
  Body(Bytes)
  End
}

///|
async fn H3::next(self : H3, client : Client, ex : Exchange) -> Piece {
  for ;; {
    if ex.gone {
      return End
    }
    if ex.parts.length() > 0 {
      let part = ex.parts[0]
      ex.parts.remove(0) |> ignore
      match part {
        @http3.Part::Head(fields) => return Head(fields)
        @http3.Part::Data(body) => return Body(body)
        @http3.Part::Trailers(fields) => {
          ex.trailers.push_iter(fields.iter())
          continue
        }
      }
    }
    let got = client.session.read(ex.id)
    if got.length() > 0 {
      ex.parts = ex.incoming.feed(got)
      self.pump()
      continue
    }
    if client.session.finished(ex.id) {
      ex.incoming.end()
      return End
    }
    ex.changed.wait()
  }
}

///|
async fn H3::write(
  self : H3,
  client : Client,
  ex : Exchange,
  data : Bytes,
  fin~ : Bool = false,
) -> Unit {
  let high_water = self.site.config().h3.high_water
  client.session.write(ex.id, data, fin~)
  self.pump()
  while client.session.buffered(ex.id) > high_water && !ex.gone {
    self.credit.wait()
  }
}

///|
async fn H3::write_head(
  self : H3,
  client : Client,
  ex : Exchange,
  fields : Array[@header.Header],
  fin~ : Bool = false,
) -> Unit {
  self.write(
    client,
    ex,
    @http3.Frame::encode(Headers(@qpack.encode(fields))),
    fin~,
  )
}

///|
async fn H3::answer(self : H3, client : Client, ex : Exchange) -> Unit {
  let fault : Ref[@http3.Code?] = Ref(None)
  let section = match self.next(client, ex) {
    Head(section) => section
    _ => return
  }
  let config = self.site.config()
  if config.h3.enable_webtransport && is_webtransport(section) {
    self.serve_wt(client, ex, section)
    return
  }
  if config.h3.enable_connect_protocol && is_h3_websocket(section) {
    self.serve_h3_ws(client, ex, section)
    return
  }
  let (verb, target) = @serve.request_of(section)
  // RFC 8470 §4: enforce Refuse, SafeOnly, and StrikeRegister replay guard.
  if ex.early &&
    !@serve.early_data_allows(
      config.early_data,
      verb,
      ticket=client.session.cid(),
      register=self.strike,
    ) {
    self.write_head(client, ex, self.site.head(425, []), fin=true)
    ex.done = true
    ex.changed.broadcast()
    self.pump()
    config.logger.access_line(
      client.session.peer().to_string(),
      verb,
      target,
      "3",
      425,
    )
    return
  }
  guard self.site.admit() else {
    self.write_head(
      client,
      ex,
      self.site.head(503, [("retry-after", "1")]),
      fin=true,
    )
    return
  }
  ex.admitted = true
  let scope = self.site.scope(
    section,
    version="3",
    peer=client.session.peer(),
    suite=client.session.suite_code(),
    early=ex.early,
  )
  let head = verb == "HEAD"
  let delivered = Ref(false)
  let frame_size = config.h3.frame_size
  let receive : @moonasgi.Receive = () => {
    for ;; {
      if ex.gone {
        return @moonasgi.Event::HttpDisconnect
      }
      if !delivered.val {
        let piece = Ok(self.next(client, ex)) catch {
          @http3.Refused::Fault(code~, ..) => Err(code)
          @http3.Refused::Malformed(_) => Err(@http3.GeneralProtocolError)
          _ => Err(@http3.InternalError)
        }
        match piece {
          Ok(Body(part)) =>
            return @moonasgi.Event::HttpRequest(body=part, more_body=true)
          Ok(Head(_)) => continue
          Ok(End) => {
            guard !ex.gone else { return @moonasgi.Event::HttpDisconnect }
            delivered.val = true
            return @moonasgi.Event::HttpRequest(body=b"", more_body=false)
          }
          Err(code) => {
            fault.val = Some(code)
            return @moonasgi.Event::HttpDisconnect
          }
        }
      }
      if ex.done {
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
          let hint = [@header.Header::of(":status", "103")]
          for link in links {
            hint.push(@header.Header::of("link", link))
          }
          self.write_head(client, ex, hint)
        }
      HttpResponseInformational(status=code, headers~) =>
        if status.val == 0 && code >= 100 && code <= 199 {
          let info = [@header.Header::of(":status", code.to_string())]
          for h in headers {
            info.push(@header.Header::of(h.0.to_lower(), h.1))
          }
          self.write_head(client, ex, info)
        }
      HttpResponseStart(status=code, headers~, trailers=promised) =>
        if status.val == 0 {
          status.val = code
          trailing.val = promised && !head
          self.write_head(client, ex, self.site.head(code, headers), fin=head)
          if head {
            complete()
          }
        }
      HttpResponseBody(body~, more_body~) =>
        if status.val != 0 {
          let last = !more_body && !trailing.val
          let mut at = 0
          while at < body.length() && !ex.gone {
            let end = @cmp.minimum(at + frame_size, body.length())
            self.write(
              client,
              ex,
              @http3.Frame::encode(Data(body[at:end].to_owned())),
              fin=last && end == body.length(),
            )
            at = end
          }
          if last {
            if body.length() == 0 {
              self.write(client, ex, b"", fin=true)
            }
            complete()
          }
        }
      HttpResponseTrailers(headers~, more_trailers~) =>
        if trailing.val {
          trailers.push_iter(headers.iter())
          if !more_trailers {
            self.write_head(
              client,
              ex,
              trailers.map(h => @header.Header::of(h.0.to_lower(), h.1)),
              fin=true,
            )
            complete()
          }
        }
      _ => ()
    }
  }
  let failed = Ref(false)
  (self.app)(scope, receive, send) catch {
    err => {
      config.logger.log(
        @moonlog.error,
        "exception in ASGI application: " + err.to_string(),
      )
      failed.val = true
    }
  }
  match fault.val {
    Some(code) =>
      raise @http3.Fault(code~, detail="the request stream was refused")
    None => ()
  }
  if !ex.gone && !ex.done {
    if status.val == 0 {
      status.val = 500
      self.write_head(client, ex, self.site.head(500, []), fin=true)
    } else if failed.val {
      client.session.reset(ex.id, @http3.InternalError.code())
    } else {
      self.write(client, ex, b"", fin=true)
    }
  }
  complete()
  if !client.session.finished(ex.id) && !ex.gone {
    client.session.stop(ex.id, @http3.NoError.code())
  }
  self.pump()
  config.logger.access_line(
    client.session.peer().to_string(),
    verb,
    target,
    "3",
    status.val,
  )
}

///|
fn H3::open(
  self : H3,
  g : @async.TaskGroup[Unit],
  client : Client,
  id : UInt64,
) -> Unit {
  if client.leaving {
    client.session.stop(id, @http3.RequestRejected.code())
    client.session.reset(id, @http3.RequestRejected.code())
    return
  }
  let ex = Exchange::new(id, self.site.config().h3, early=!client.connected)
  client.exchanges[id] = ex
  if id >= client.next_request {
    client.next_request = id + 4UL
  }
  g.spawn_bg(allow_failure=true, () => {
    let refused = Ok(self.answer(client, ex)) catch {
      @http3.Refused::Fault(code~, ..) => Err(code)
      @http3.Refused::Malformed(_) => Err(@http3.GeneralProtocolError)
      _ => Err(@http3.InternalError)
    }
    match refused {
      Ok(_) => ()
      Err(code) => self.abort(client, code) catch { _ => () }
    }
    client.session.release(id)
    client.exchanges.remove(id)
    if ex.admitted {
      self.site.finished() catch {
        _ => ()
      }
    }
    self.pump() catch {
      _ => ()
    }
  })
}
