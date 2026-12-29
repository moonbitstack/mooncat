// Streaming bridge for `@moonhttp/ws`. Frame header parsing, length validation,
// and mask XOR decoding are 100% delegated to `@ws.decode` / `@ws.decode_extension`.

///|
/// Read one WebSocket frame off `reader`, delegating frame parsing and unmasking
/// to `@moonhttp/ws`.
pub async fn read_frame(
  reader : &@io.Reader,
  client~ : Bool = true,
  limit~ : Int32 = @ws.limit,
) -> @ws.Frame {
  next_frame(reader, client~, limit~, extended=false).0
}

///|
/// Read one frame (optionally allowing RSV1 for `permessage-deflate`) by buffering
/// the header/payload slice and calling `@ws.decode` / `@ws.decode_extension`.
/// Header bounds are validated early via `@ws.check` / `@ws.check_extension` so an
/// oversized length is refused before reading its payload.
async fn next_frame(
  reader : &@io.Reader,
  client~ : Bool,
  limit~ : Int32,
  extended~ : Bool,
) -> (@ws.Frame, Bool) {
  let buf = Buffer()
  let head = reader.read_exactly(2)
  buf.write_bytesview(head)
  let b0 = head[0].to_int()
  let b1 = head[1].to_int()
  let mut len = (b1 & 0x7f).to_int64()
  if len == 126L {
    let ext = reader.read_exactly(2)
    buf.write_bytesview(ext)
    len = @fixed.read_u16(ext[:]).unwrap().to_int64()
  } else if len == 127L {
    let ext = reader.read_exactly(8)
    buf.write_bytesview(ext)
    len = @fixed.read_u64(ext[:]).unwrap().reinterpret_as_int64()
  }
  if extended {
    ignore(@ws.check_extension(b0, b1, len, client~, limit~))
  } else {
    ignore(@ws.check(b0, b1, len, client~, limit~))
  }
  if (b1 & 0x80) != 0 {
    buf.write_bytesview(reader.read_exactly(4))
  }
  buf.write_bytesview(reader.read_exactly(len.to_int()))
  let wire = buf.to_bytes()
  if extended {
    match @ws.decode_extension(wire[:], client~, limit~) {
      Some((frame, _, rsv1)) => (frame, rsv1)
      None => raise @ws.Refused::Protocol("incomplete websocket frame")
    }
  } else {
    match @ws.decode(wire[:], client~, limit~) {
      Some((frame, _)) => (frame, false)
      None => raise @ws.Refused::Protocol("incomplete websocket frame")
    }
  }
}

///|
/// Read one complete WebSocket message off `reader`, handling interleaved pings
/// and close echoes on `writer`.
pub async fn read_message(
  reader : &@io.Reader,
  writer : &@io.Writer,
  limit~ : Int32 = @ws.limit,
) -> @ws.Message {
  let assembling = @ws.Reader::new(limit~)
  for ;; {
    let frame = read_frame(reader, limit~)
    let step = assembling.feed(frame)
    match step.reply {
      Some(reply) => writer.write(reply.encode())
      None => ()
    }
    match step.message {
      Some(message) => return message
      None => ()
    }
  }
}
