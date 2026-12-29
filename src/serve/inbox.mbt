// HTTP/1.1 pipelined pre-read buffer and header utilities.

///|
/// What a connection has read but not yet consumed.
priv struct Inbox {
  reader : &@io.Reader
  mut held : Bytes
  mut refused : @http1.Refused?
}

///|
fn Inbox::new(reader : &@io.Reader) -> Inbox {
  { reader, held: b"", refused: None, }
}

///|
async fn Inbox::fill(self : Inbox) -> Bool {
  match self.reader.read_some() {
    Some(more) => {
      let buf = Buffer()
      buf.write_bytesview(self.held)
      buf.write_bytesview(more)
      self.held = buf.to_bytes()
      true
    }
    None => false
  }
}

///|
async fn Inbox::settle(
  self : Inbox,
  ended : Ref[Bool],
  settled : @cond_var.Cond,
  limit : Int32,
) -> Unit {
  @async.with_task_group(g => {
    g.spawn_bg(no_wait=true, () => {
      while self.held.length() < limit {
        if !self.fill() {
          g.return_immediately(())
          return
        }
      }
    })
    while !ended.val {
      settled.wait()
    }
  })
}

///|
fn Inbox::consume(self : Inbox, n : Int32) -> Unit {
  self.held = self.held[n:].to_owned()
}

///|
async fn Inbox::head(self : Inbox, limits : @http1.Limits) -> @http1.Request? {
  for ;; {
    let outcome : Result[(@http1.Request, Int32), @http1.Refused] = Ok(
      @http1.request(self.held[:], limits~),
    ) catch {
      e => Err(e)
    }
    match outcome {
      Ok((req, used)) => {
        self.consume(used)
        return Some(req)
      }
      Err(Partial) => if !self.fill() { return None }
      Err(e) => {
        self.refused = Some(e)
        return None
      }
    }
  }
}

///|
async fn Inbox::upto(self : Inbox, max : Int32) -> Bytes {
  if self.held.length() == 0 && !self.fill() {
    return b""
  }
  let take = if self.held.length() < max { self.held.length() } else { max }
  let out = self.held[0:take].to_owned()
  self.consume(take)
  out
}

///|
async fn Inbox::next_chunk(self : Inbox) -> Bytes? {
  for ;; {
    let outcome : Result[@http1.Chunk, @http1.Refused] = Ok(
      @http1.chunked(self.held[:]),
    ) catch {
      e => Err(e)
    }
    match outcome {
      Ok(Piece(part, used)) => {
        self.consume(used)
        if part.length() > 0 {
          return Some(part)
        }
      }
      Ok(Done(_, used)) => {
        self.consume(used)
        return None
      }
      Err(Partial) => if !self.fill() { return None }
      Err(e) => {
        self.refused = Some(e)
        return None
      }
    }
  }
}

///|
async fn next_head(inbox : Inbox, config : @config.Config) -> @http1.Request? {
  match
    @async.with_timeout_opt(config.timeout_keep_alive, () => {
      inbox.head(@http1.Limits::new(head=config.max_head_size))
    }) {
    Some(req) => req
    None => None
  }
}

///|
fn refusal(status : Int32) -> String {
  let body = "Invalid HTTP request received."
  "HTTP/1.1 \{status} \{@http1.phrase(status)}\r\n" +
  "content-type: text/plain; charset=utf-8\r\n" +
  "content-length: \{body.length()}\r\nconnection: close\r\n\r\n" +
  body
}

///|
fn fields_map(fields : Array[@header.Header]) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  for f in fields {
    let (k, v) = f.ascii()
    out[k] = v
  }
  out
}

///|
fn fields_pairs(fields : Array[@header.Header]) -> Array[(String, String)] {
  fields.map(f => f.ascii())
}

///|
async fn write_chunk(writer : &@io.Writer, body : Bytes) -> Unit {
  if body.length() == 0 {
    return
  }
  writer.write(@http1.chunk(body[:]))
}
