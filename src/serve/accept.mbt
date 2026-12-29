// TCP accept loop, TLS handshake wrapper, and self-connect wake-up.

///|
/// Pull connections off the listener and spawn a handler for each.
async fn accept_loop(
  g : @async.TaskGroup[Unit],
  server : @socket.TcpServer,
  app : @moonasgi.AsgiApp,
  load : Load,
  config : @config.Config,
  bound : @socket.Addr,
  tls : @tls.Server?,
  speak : Speak,
  state : Map[String, Json],
) -> Unit {
  let slots = match config.max_connections {
    Some(n) => Some(@async.Semaphore(n))
    None => None
  }
  for ;; {
    if slots is Some(sem) {
      sem.acquire()
    }
    let (conn, peer) = server.accept()
    if load.stopping {
      conn.close()
      break
    }
    g.spawn_bg(
      () => {
        load.connections += 1
        defer {
          conn.close()
          load.connections -= 1
          if slots is Some(sem) {
            sem.release()
          }
        }
        contain(config.allow_failure, () => {
          let (stream, scheme) = match tls {
            Some(c) =>
              match
                @async.with_timeout_opt(config.timeout_handshake, () => {
                  secure(conn, c, config.cleartext)
                }) {
                Some(opened) => opened
                None => return
              }
            None => (@tcp.Conn::plain(conn), "http")
          }
          let chain = match tls {
            Some(c) => c.chain
            None => []
          }
          let link = {
            scheme,
            bound: Some(bound),
            peer: Some(peer),
            tls: tls_facts(stream, chain),
            early: false,
            state,
          }
          let h2 = match speak {
            H2 => Some(true)
            Both => speaks_h2(stream, config)
          }
          match h2 {
            Some(true) => drive_h2(app, stream, config, link, load)
            Some(false) => serve_conn(app, stream, stream, link, config, load)
            None => ()
          }
          stream.shutdown() catch {
            _ => ()
          }
        })
      },
      allow_failure=config.allow_failure,
    )
  }
}

///|
/// Upgrade a socket to TLS, or keep it cleartext when sniffing allows.
async fn secure(
  sock : @socket.Tcp,
  server : @tls.Server,
  cleartext : Bool,
) -> (@tcp.Conn, String) {
  guard cleartext else { return (@tcp.Conn::server(sock, server), "https") }
  let conn = @tcp.Conn::plain(sock)
  if conn.opens_tls() {
    (conn.secure(server), "https")
  } else {
    (conn, "http")
  }
}

///|
/// Wake the acceptor via self-connect so it observes `stopping` and returns.
async fn stop_accepting(server : @socket.TcpServer, load : Load) -> Unit {
  load.stopping = true
  let bound = server.addr
  let host = match bound.to_string() {
    text if text.has_prefix("0.0.0.0:") => "127.0.0.1"
    text if text.has_prefix("[::]:") => "[::1]"
    text => text[:text.rev_find(":").unwrap_or(text.length())].to_owned()
  }
  let knock = @socket.Tcp::connect(
    @socket.Addr::parse("\{host}:\{bound.port()}"),
  ) catch {
    _ => return
  }
  knock.close()
}

///|
/// Run `body`, swallowing its failure when `allow_failure` is enabled.
async fn contain(allow_failure : Bool, body : async () -> Unit) -> Unit {
  if allow_failure {
    body() catch {
      _ => ()
    }
  } else {
    body()
  }
}
