// RFC 8441 Extended CONNECT WebSocket over HTTP/2.

///|
/// Whether an HTTP/2 request head is an RFC 8441 Extended CONNECT for WebSocket.
pub fn is_h2_websocket(fields : Array[@header.Header]) -> Bool {
  let mut is_connect = false
  let mut is_ws = false
  for f in fields {
    let (k, v) = f.ascii()
    if k == ":method" && v == "CONNECT" {
      is_connect = true
    } else if k == ":protocol" && v.to_lower() == "websocket" {
      is_ws = true
    }
  }
  is_connect && is_ws
}

///|
/// Serve an RFC 8441 Extended CONNECT WebSocket stream over HTTP/2 using `@moonhttp/ws`.
async fn H2::serve_ws(
  self : H2,
  app : @moonasgi.AsgiApp,
  ex : Exchange,
  fields : Array[@header.Header],
) -> Unit {
  let (_, target) = request_line(fields)
  let (raw_path, query) = split_query(target)
  let pairs : Array[(String, String)] = []
  for f in fields {
    let (k, v) = f.ascii()
    if k.length() > 0 && k[0] != ':' {
      pairs.push((k, v))
    }
  }
  let (client, scheme) = seen_from(
    self.link,
    self.config,
    pairs,
    if self.link.scheme == "https" {
      "wss"
    } else {
      "ws"
    },
    websocket=true,
  )
  let scope = @moonasgi.Scope::WebSocket(
    @moonasgi.WebSocketScope::new(
      path=@utf8.decode_lossy(percent_decode(raw_path)),
      http_version="2",
      scheme~,
      raw_path=@utf8.encode(raw_path),
      query_string=@utf8.encode(query),
      root_path=self.config.root_path,
      headers=pairs,
      client?,
      server?=server_pair(self.link.bound),
      extensions=ws_extensions(self.link),
      state=self.link.state.copy(),
    ),
  )
  let connected = Ref(false)
  let held = Ref(b"")
  let reader = @ws.Reader::new(limit=self.config.ws.max_size)
  let receive : @moonasgi.Receive = () => {
    if !connected.val {
      connected.val = true
      return @moonasgi.Event::WebSocketConnect
    }
    for ;; {
      if held.val.length() > 0 {
        match
          @ws.decode(held.val[:], client=true, limit=self.config.ws.max_size) {
          Some((frame, used)) => {
            held.val = held.val[used:].to_owned()
            let step = reader.feed(frame)
            if step.reply is Some(reply) {
              self.write(ex, reply.encode(), end=false)
            }
            if step.message is Some(msg) {
              return match msg {
                Text(t) =>
                  @moonasgi.Event::WebSocketReceive(text=Some(t), bytes=None)
                Binary(b) =>
                  @moonasgi.Event::WebSocketReceive(text=None, bytes=Some(b))
                Close(status~, reason~) =>
                  @moonasgi.Event::WebSocketDisconnect(
                    code=status,
                    reason=Some(@utf8.decode_lossy(reason[:])),
                  )
              }
            }
            continue
          }
          None => ()
        }
      }
      if ex.gone || (ex.ended && ex.body.is_empty()) {
        return @moonasgi.Event::WebSocketDisconnect(code=1005, reason=None)
      }
      match ex.body.pop_front() {
        Some(part) => {
          self.wire.acknowledge(ex.id, part.length()) catch {
            _ => ()
          }
          self.flush() catch {
            _ => ()
          }
          let buf = Buffer()
          buf.write_bytesview(held.val)
          buf.write_bytesview(part)
          held.val = buf.to_bytes()
        }
        None => ex.changed.wait()
      }
    }
  }
  let send : @moonasgi.Send = event => {
    match event {
      WebSocketAccept(subprotocol~, headers~) => {
        let out = [@header.Header::of(":status", "200")]
        if subprotocol is Some(sp) {
          out.push(@header.Header::of("sec-websocket-protocol", sp))
        }
        for h in headers {
          out.push(@header.Header::of(h.0.to_lower(), h.1))
        }
        self.wire.headers(ex.id, out)
        self.flush()
      }
      WebSocketSendText(text) =>
        self.write(
          ex,
          @ws.Frame::{ fin: true, opcode: Text, payload: @utf8.encode(text), }.encode(),
          end=false,
        )
      WebSocketSendBytes(bytes) =>
        self.write(
          ex,
          @ws.Frame::{ fin: true, opcode: Binary, payload: bytes, }.encode(),
          end=false,
        )
      WebSocketClose(code~, reason~) =>
        self.write(ex, @ws.close(code, reason~), end=true)
      _ => ()
    }
  }
  app(scope, receive, send) catch {
    _ => ()
  }
  ex.done = true
  ex.changed.broadcast()
}
