// HTTP/3 connection management, QPACK control streams, Alt-Svc advertisement,
// and graceful GOAWAY draining (RFC 9114, RFC 9204).

///|
/// A peer's unidirectional stream, once its type has arrived.
priv enum Uni {
  Opening(Bytes)
  Control(@http3.Control)
  Encoder(@http3.Encoder)
  Decoder(@http3.Decoder)
  Ignored
}

///|
/// One client HTTP/3 connection.
priv struct Client {
  session : @conn.Session[@socket.Addr]
  wire : @http3.Conn
  exchanges : Map[UInt64, Exchange]
  uni : Map[UInt64, Uni]
  wt : Map[UInt64, WtSession]
  mut control : UInt64?
  mut next_request : UInt64
  mut leaving : Bool
  mut connected : Bool
}

///|
/// The HTTP/3 listener.
priv struct H3 {
  ep : Endpoint
  server : @conn.Endpoint[@socket.Addr]
  site : @serve.Site
  app : @moonasgi.AsgiApp
  clients : Map[Bytes, Client]
  strike : @serve.MemoryStrike
  credit : @cond_var.Cond
}

///|
async fn H3::pump(self : H3) -> Unit {
  quic_pump(self.ep, self.server)
}

///|
async fn H3::abort(self : H3, client : Client, code : @http3.Code) -> Unit {
  client.session.close(code.code(), b"", now(), application=true)
  for _, ex in client.exchanges {
    ex.cut()
  }
  for _, wt in client.wt {
    wt.close()
  }
  self.clients.remove(client.session.cid())
  self.pump()
}

///|
fn join(a : Bytes, b : BytesView) -> Bytes {
  let out = Buffer()
  out.write_bytesview(a)
  out.write_bytesview(b)
  out.to_bytes()
}

///|
fn classify(
  client : Client,
  h3cfg : @config.H3Config,
  bytes : Bytes,
) -> Uni raise @http3.Refused {
  let (kind, at) = match @http3.Stream::decode(bytes[:]) {
    Some(v) => v
    None => return Opening(bytes)
  }
  client.wire.open_stream(kind)
  let rest = bytes[at:].to_owned()
  match kind {
    ControlKind => {
      let reader = @http3.Control::new(limit=h3cfg.max_field_section_size)
      if reader.feed(rest) is Some(settings) {
        client.wire.accept_settings(settings)
      }
      Control(reader)
    }
    EncoderKind => {
      let reader = @http3.Encoder::new(
        limit=h3cfg.qpack_table_capacity.to_int(),
      )
      reader.feed(rest)
      Encoder(reader)
    }
    DecoderKind => {
      let reader = @http3.Decoder::new()
      reader.feed(rest)
      Decoder(reader)
    }
    PushKind(_) | ReservedKind(_) => Ignored
  }
}

///|
async fn H3::read_uni(
  self : H3,
  client : Client,
  id : UInt64,
) -> Unit raise @http3.Refused {
  let got = client.session.read(id)
  self.pump() catch {
    _ => ()
  }
  let known = client.uni.get(id)
  let bytes = match known {
    Some(Opening(held)) => join(held, got[:])
    _ => got
  }
  let h3cfg = self.site.config().h3
  match known {
    None | Some(Opening(_)) => client.uni[id] = classify(client, h3cfg, bytes)
    Some(Control(reader)) =>
      if reader.feed(got) is Some(settings) {
        client.wire.accept_settings(settings)
      }
    Some(Encoder(reader)) => reader.feed(got)
    Some(Decoder(reader)) => reader.feed(got)
    Some(Ignored) => ()
  }
  if client.session.finished(id) {
    match client.uni.get(id) {
      Some(Control(reader)) => reader.end()
      Some(Encoder(reader)) => reader.end()
      Some(Decoder(reader)) => reader.end()
      Some(Opening(_)) =>
        raise @http3.Fault(
          code=@http3.FrameError,
          detail="a unidirectional stream ending inside its type",
        )
      Some(Ignored) | None => ()
    }
    client.uni.remove(id)
  }
}

///|
async fn H3::on_uni(self : H3, client : Client, id : UInt64) -> Unit {
  let outcome = Ok(self.read_uni(client, id)) catch {
    @http3.Refused::Fault(code~, ..) => Err(code)
    @http3.Refused::Malformed(_) => Err(@http3.GeneralProtocolError)
  }
  match outcome {
    Ok(_) => ()
    Err(code) => self.abort(client, code) catch { _ => () }
  }
}

///|
async fn H3::dispatch(self : H3, g : @async.TaskGroup[Unit]) -> Unit {
  let h3cfg = self.site.config().h3
  for session in self.server.take_busy() {
    let client = match self.clients.get(session.cid()) {
      Some(c) => c
      None => {
        let c : Client = {
          session,
          wire: @http3.Conn::new(
            Server,
            @http3.Settings::new(
              h3cfg.qpack_table_capacity,
              h3cfg.max_field_section_size,
              h3cfg.qpack_blocked_streams,
              enable_connect_protocol=h3cfg.enable_connect_protocol,
            ),
          ),
          exchanges: Map([]),
          uni: Map([]),
          wt: Map([]),
          control: None,
          next_request: 0UL,
          leaving: false,
          connected: false,
        }
        self.clients[session.cid()] = c
        c
      }
    }
    for event in session.take_events() {
      match event {
        Connected => {
          client.connected = true
          let id = session.open_uni()
          client.control = Some(id)
          session.write(id, client.wire.open_control_stream())
        }
        Readable(id) if (id & 2UL) != 0UL => self.on_uni(client, id)
        Readable(id) =>
          match client.exchanges.get(id) {
            Some(ex) => ex.changed.broadcast()
            None => self.open(g, client, id)
          }
        Reset(id, _) =>
          if client.exchanges.get(id) is Some(ex) {
            ex.cut()
          } else {
            self.on_uni_reset(client, id)
          }
        Stopped(id, _) =>
          if client.exchanges.get(id) is Some(ex) {
            ex.cut()
            session.reset(id, @http3.RequestCancelled.code())
          }
        Closed(_) => {
          for _, ex in client.exchanges {
            ex.cut()
          }
          for _, wt in client.wt {
            wt.close()
          }
          self.clients.remove(session.cid())
        }
        Datagram => ()
      }
    }
  }
  self.credit.broadcast()
}

///|
async fn H3::on_uni_reset(self : H3, client : Client, id : UInt64) -> Unit {
  guard client.uni.get(id) is Some(stream) else { return }
  client.uni.remove(id)
  let fault = match stream {
    Control(_) | Decoder(_) => Some(@http3.Code::ClosedCriticalStream)
    Encoder(_) => Some(@http3.Code::ClosedCriticalStream)
    Opening(_) | Ignored => None
  }
  if fault is Some(code) {
    self.abort(client, code) catch {
      _ => ()
    }
  }
}

///|
fn H3::leave(self : H3) -> Unit {
  for _, client in self.clients {
    guard !client.leaving else { continue }
    client.leaving = true
    if client.control is Some(id) {
      client.session.write(
        id,
        @http3.Frame::encode(GoAway(client.next_request)),
      )
    }
  }
}

///|
/// Serve HTTP/3 beside the server's TCP listener, on UDP at the same address.
pub async fn serve_site(
  app : @moonasgi.AsgiApp,
  site : @serve.Site,
  tls : @tls.Server,
  transport~ : @conn.Config = @conn.Config::default(),
  tick_ms~ : Int32 = 20,
) -> Unit {
  let cid = match @serve.worker() {
    Some(index) => Some(issued_by(index, entropy))
    None => None
  }
  let h3 : H3 = {
    ep: worker_endpoint(site.bound()),
    server: @conn.Endpoint::server(transport, tls, rand=entropy, cid?),
    site,
    app,
    clients: Map([]),
    strike: @serve.MemoryStrike::new(),
    credit: @cond_var.Cond(),
  }
  @async.with_task_group(g => {
    defer {
      for _, client in h3.clients {
        client.session.close(
          @http3.NoError.code(),
          b"",
          now(),
          application=true,
        )
      }
      @async.protect_from_cancel(() => h3.pump()) catch {
        _ => ()
      }
    }
    let _ : @async.Task[Unit] = g.spawn(() => {
      for ;; {
        let (datagram, from) = h3.ep.recv_datagram()
        h3.server.recv(datagram, from, now(), wall=wall()) catch {
          _ => ()
        }
        h3.dispatch(g)
        h3.pump() catch {
          _ => ()
        }
      }
    })
    for ;; {
      @async.sleep(tick_ms)
      h3.server.tick(now())
      if site.stopping() {
        h3.leave()
      }
      h3.dispatch(g)
      h3.pump() catch {
        _ => ()
      }
    }
  })
}

///|
fn entropy(n : Int32) -> Bytes {
  guard @env.rand(n) is Some(bytes) else { abort("no system entropy") }
  bytes
}

///|
/// Serve HTTP/1.1, HTTP/2 and HTTP/3 together under one certificate, TCP and UDP on the same port.
pub async fn serve_config(
  app : @moonasgi.AsgiApp,
  config : @config.Config,
  cert : @serve.TlsCert,
  suites? : Array[@record.Suite],
  suites12? : Array[@record.Suite12],
  tickets? : @tls.Tickets,
  transport? : @conn.Config,
  listening? : @serve.Listening,
) -> Unit {
  if config.workers > 1 && @serve.worker() is None {
    return supervise_with_relay(config)
  }
  let tcp = cert.load(suites?, suites12?, tickets?)
  let early = if config.early_data is Off { 0 } else { config.early_data_size }
  let udp = cert.load(alpn=["h3"], suites?, tickets?, early~)
  @serve.serve_tls_beside(
    app,
    config,
    tcp,
    site => {
      serve_site(
        app,
        site,
        udp,
        transport=transport.unwrap_or(@conn.Config::default()),
      )
    },
    alt_svc="h3=\":{port}\"; ma=86400",
    listening?,
  )
}
