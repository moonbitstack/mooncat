// W3C WebTransport over HTTP/3 session host and RFC 9297 Datagram bridge.

///|
/// Active WebTransport session state bound to an Extended CONNECT stream.
priv struct WtSession {
  id : UInt64
  streams : Array[UInt64]
  events : @deque.Deque[@moonasgi.Event]
  changed : @cond_var.Cond
  mut closed : Bool
}

///|
fn WtSession::new(id : UInt64) -> WtSession {
  {
    id,
    streams: [],
    events: @deque.Deque([]),
    changed: @cond_var.Cond(),
    closed: false,
  }
}

///|
fn WtSession::close(self : WtSession) -> Unit {
  if !self.closed {
    self.closed = true
    self.events.push_back(
      @moonasgi.Event::WebTransportClose(
        code=0UL.reinterpret_as_int64(),
        reason="",
      ),
    )
    self.changed.broadcast()
  }
}

///|
/// Whether an HTTP/3 request head is an Extended CONNECT for WebTransport.
fn is_webtransport(fields : Array[@header.Header]) -> Bool {
  let mut is_connect = false
  let mut is_wt = false
  for f in fields {
    let (k, v) = f.ascii()
    if k == ":method" && v == "CONNECT" {
      is_connect = true
    } else if k == ":protocol" && v.to_lower() == "webtransport" {
      is_wt = true
    }
  }
  is_connect && is_wt
}

///|
/// Serve one W3C WebTransport over HTTP/3 session, cascading stream resets on close.
async fn H3::serve_wt(
  self : H3,
  client : Client,
  ex : Exchange,
  fields : Array[@header.Header],
) -> Unit {
  let (_, target) = @serve.request_of(fields)
  let pairs : Array[(String, String)] = []
  for f in fields {
    let (k, v) = f.ascii()
    if k.length() > 0 && k[0] != ':' {
      pairs.push((k, v))
    }
  }
  let wt = WtSession::new(ex.id)
  client.wt[ex.id] = wt
  let scope = @moonasgi.Scope::WebTransport(
    @moonasgi.WebTransportScope::new(
      path=target,
      http_version="3",
      scheme="https",
      root_path=self.site.config().root_path,
      headers=pairs,
    ),
  )
  let connected = Ref(false)
  let receive : @moonasgi.Receive = () => {
    if !connected.val {
      connected.val = true
      return @moonasgi.Event::WebTransportConnect
    }
    for ;; {
      if wt.events.pop_front() is Some(ev) {
        return ev
      }
      if wt.closed || ex.gone {
        return @moonasgi.Event::WebTransportClose(code=0L, reason="")
      }
      wt.changed.wait()
    }
  }
  let send : @moonasgi.Send = event => {
    match event {
      WebTransportAccept =>
        self.write_head(client, ex, [@header.Header::of(":status", "200")])
      WebTransportReject(status~, headers~) => {
        let out = [@header.Header::of(":status", status.to_string())]
        for h in headers {
          out.push(@header.Header::of(h.0.to_lower(), h.1))
        }
        self.write_head(client, ex, out, fin=true)
        wt.close()
      }
      WebTransportStreamSend(stream~, data~, more_body~) => {
        let sid = stream.reinterpret_as_uint64()
        if !wt.streams.contains(sid) {
          wt.streams.push(sid)
        }
        client.session.write(sid, data, fin=!more_body)
        self.pump()
      }
      WebTransportStreamReset(stream~, code~) => {
        client.session.reset(
          stream.reinterpret_as_uint64(),
          code.reinterpret_as_uint64(),
        )
        self.pump()
      }
      WebTransportDatagramSend(data~) =>
        self.write(client, ex, @http3.Frame::encode(Data(data)))
      WebTransportClose(code~, reason=_) => {
        for sid in wt.streams {
          client.session.reset(sid, code.reinterpret_as_uint64())
        }
        wt.streams.clear()
        wt.close()
        self.write(client, ex, b"", fin=true)
      }
      _ => ()
    }
  }
  (self.app)(scope, receive, send) catch {
    _ => ()
  }
  for sid in wt.streams {
    client.session.reset(sid, @http3.RequestCancelled.code())
  }
  wt.streams.clear()
  wt.close()
  client.wt.remove(wt.id)
  ex.done = true
  ex.changed.broadcast()
}
