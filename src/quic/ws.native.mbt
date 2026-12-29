// RFC 9220 Extended CONNECT WebSocket over HTTP/3.

///|
/// Whether an HTTP/3 request head is an RFC 9220 Extended CONNECT for WebSocket.
fn is_h3_websocket(fields : Array[@header.Header]) -> Bool {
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
/// RFC 9220 WebSocket over HTTP/3 Extended CONNECT handler.
async fn H3::serve_h3_ws(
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
  let scope = @moonasgi.Scope::WebSocket(
    @moonasgi.WebSocketScope::new(
      path=target,
      http_version="3",
      scheme="wss",
      root_path=self.site.config().root_path,
      headers=pairs,
    ),
  )
  let connected = Ref(false)
  let held = Ref(b"")
  let reader = @ws.Reader::new(limit=self.site.config().ws.max_size)
  let receive : @moonasgi.Receive = () => {
    if !connected.val {
      connected.val = true
      return @moonasgi.Event::WebSocketConnect
    }
    for ;; {
      if held.val.length() > 0 {
        match
          @ws.decode(
            held.val[:],
            client=true,
            limit=self.site.config().ws.max_size,
          ) {
          Some((frame, used)) => {
            held.val = held.val[used:].to_owned()
            let step = reader.feed(frame)
            if step.reply is Some(reply) {
              self.write(client, ex, @http3.Frame::encode(Data(reply.encode())))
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
      match self.next(client, ex) {
        Body(data) => held.val = join(held.val, data[:])
        Head(_) => continue
        End =>
          return @moonasgi.Event::WebSocketDisconnect(code=1005, reason=None)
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
        self.write_head(client, ex, out)
      }
      WebSocketSendText(text) =>
        self.write(
          client,
          ex,
          @http3.Frame::encode(
            Data(
              @ws.Frame::{
                fin: true,
                opcode: Text,
                payload: @utf8.encode(text),
              }.encode(),
            ),
          ),
        )
      WebSocketSendBytes(bytes) =>
        self.write(
          client,
          ex,
          @http3.Frame::encode(
            Data(
              @ws.Frame::{ fin: true, opcode: Binary, payload: bytes, }.encode(),
            ),
          ),
        )
      WebSocketClose(code~, reason~) =>
        self.write(
          client,
          ex,
          @http3.Frame::encode(Data(@ws.close(code, reason~))),
          fin=true,
        )
      _ => ()
    }
  }
  (self.app)(scope, receive, send) catch {
    _ => ()
  }
  ex.done = true
  ex.changed.broadcast()
}
