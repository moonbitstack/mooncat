// HTTP/2 connection loop, GOAWAY draining, flow-control writes, and h2c entry points.

///|
/// One HTTP/2 connection: the socket, the state machine, and the streams being answered.
priv struct H2 {
  conn : @tcp.Conn
  wire : @http2.Conn
  lock : @async.Mutex
  config : @config.Config
  link : Link
  load : Load
  exchanges : Map[Int32, Exchange]
  credit : @cond_var.Cond
  mut draining : Bool
  mut idle_since : Int64
}

///|
async fn H2::flush(self : H2) -> Unit {
  self.lock.acquire()
  defer self.lock.release()
  let out = self.wire.take()
  if out.length() > 0 {
    self.conn.write(out)
  }
}

///|
async fn H2::write(self : H2, ex : Exchange, data : Bytes, end~ : Bool) -> Unit {
  if data.length() == 0 {
    if end {
      self.wire.end(ex.id)
      self.flush()
    }
    return
  }
  let mut at = 0
  while at < data.length() && !ex.gone {
    let room = self.wire.window(ex.id)
    if room > 0 {
      let n = @cmp.minimum(room, data.length() - at)
      self.wire.data(ex.id, data[at:at + n], end=end && at + n == data.length())
      at += n
      self.flush()
    } else {
      self.credit.wait()
    }
  }
}

///|
async fn H2::open(
  self : H2,
  g : @async.TaskGroup[Unit],
  app : @moonasgi.AsgiApp,
  id : Int32,
  fields : Array[@header.Header],
) -> Unit {
  if !self.load.enter(self.config.limit_concurrency) {
    self.config.logger.log(
      @moonlog.warn, "Exceeded concurrency limit, refusing with 503",
    )
    self.wire.headers(
      id,
      h2_response_headers(503, [("retry-after", "1")], self.config),
      end=true,
    )
    self.flush()
    return
  }
  let ex = Exchange::new(id)
  self.exchanges[id] = ex
  g.spawn_bg(allow_failure=true, () => {
    self.serve(app, ex, fields) catch {
      _ => ()
    }
    self.load.leave_req()
    self.exchanges.remove(id)
    self.idle_since = @async.now()
    if self.load.count(self.config) {
      self.leave()
    }
  })
}

///|
/// Stop taking new streams: GOAWAY naming the last one taken, then drain open ones.
async fn H2::leave(self : H2) -> Unit {
  if !self.draining {
    self.draining = true
    self.wire.goaway() catch {
      _ => ()
    }
    self.flush() catch {
      _ => ()
    }
  }
}

///|
async fn H2::read(
  self : H2,
  g : @async.TaskGroup[Unit],
  app : @moonasgi.AsgiApp,
) -> Unit {
  let tick = self.config.timeout_keep_alive
  for ;; {
    if self.draining && self.exchanges.is_empty() {
      return
    }
    let event = self.wire.next() catch {
      _ => {
        self.flush() catch {
          _ => ()
        }
        return
      }
    }
    match event {
      NeedData => {
        self.flush()
        match @async.with_timeout_opt(tick, () => self.conn.read_some()) {
          Some(got) => self.wire.receive(got.unwrap_or(b"")[:])
          None =>
            if self.exchanges.is_empty() &&
              @async.now() - self.idle_since >= tick.to_int64() {
              self.leave()
              return
            }
        }
      }
      Request(stream~, fields~) =>
        if !self.draining {
          self.open(g, app, stream, fields)
        }
      Data(stream~, data~) =>
        match self.exchanges.get(stream) {
          Some(ex) => {
            ex.body.push_back(data)
            ex.changed.broadcast()
          }
          None => self.wire.acknowledge(stream, data.length()) catch { _ => () }
        }
      End(stream~) =>
        if self.exchanges.get(stream) is Some(ex) {
          ex.ended = true
          ex.changed.broadcast()
        }
      Reset(stream~, ..) => {
        if self.exchanges.get(stream) is Some(ex) {
          ex.cut()
        }
        self.credit.broadcast()
      }
      WindowUpdated(..) | Settings(_) => self.credit.broadcast()
      GoAway(..) => ()
      Closed => return
      _ => ()
    }
  }
}

///|
/// Drive one HTTP/2 connection to its end.
async fn drive_h2(
  app : @moonasgi.AsgiApp,
  conn : @tcp.Conn,
  config : @config.Config,
  link : Link,
  load : Load,
) -> Unit {
  let limits = config.h2
  let wire = @http2.Conn::new(
    Server,
    settings=@http2.Settings::new(
      max_concurrent_streams=Some(limits.max_streams),
      initial_window_size=limits.window,
      max_frame_size=limits.max_frame,
      max_header_list_size=Some(limits.max_header_list),
    ),
  )
  let widen = limits.connection_window - @http2.initial.initial_window_size
  if widen > 0 {
    wire.widen(0, widen)
  }
  let h2 : H2 = {
    conn,
    wire,
    lock: @async.Mutex(),
    config,
    link,
    load,
    exchanges: Map([]),
    credit: @cond_var.Cond(),
    draining: false,
    idle_since: @async.now(),
  }
  @async.with_task_group(g => {
    defer {
      for _, ex in h2.exchanges {
        ex.cut()
      }
      h2.credit.broadcast()
    }
    h2.flush()
    h2.read(g, app)
  })
}

///|
async fn speaks_h2(conn : @tcp.Conn, config : @config.Config) -> Bool? {
  match conn.alpn() {
    Some(protocol) => Some(protocol == "h2")
    None =>
      @async.with_timeout_opt(config.timeout_keep_alive, () => {
        conn.starts_with(@http2.preface[:])
      })
  }
}

///|
/// Serve a moonasgi ASGI application over **HTTP/2 cleartext (h2c)** only.
pub async fn serve_h2c(
  app : @moonasgi.AsgiApp,
  host~ : String = "127.0.0.1",
  port~ : Int32 = @config.port,
  listening? : Listening,
) -> Unit {
  serve_h2c_config(app, @config.Config::new(host~, port~), listening?)
}

///|
/// Serve a moonasgi ASGI application over h2c under an explicit `Config`.
pub async fn serve_h2c_config(
  app : @moonasgi.AsgiApp,
  config : @config.Config,
  listening? : Listening,
) -> Unit {
  run(app, config, ShutdownHandle::new(), None, H2, listening?)
}
