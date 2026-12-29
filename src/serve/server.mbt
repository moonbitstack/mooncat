///|
/// Percent-decode a request target's path into the characters ASGI's `path` carries.
fn percent_decode(target : String) -> Bytes {
  @moonurl.unescape(@utf8.encode(target)[:])
}

///|
/// An address as the `(host, port)` pair ASGI's `client` and `server` carry.
fn addr_pair(addr : @socket.Addr) -> (String, Int32) {
  let text = addr.to_string()
  for i = text.length() - 1; i >= 0; i = i - 1 {
    if text[i] == ':' {
      return (text[0:i].to_owned(), addr.port())
    }
  }
  (text, addr.port())
}

///|
/// The listening address as ASGI's `server`.
fn server_pair(addr : @socket.Addr?) -> (String, Int32?)? {
  match addr {
    Some(a) => {
      let (host, port) = addr_pair(a)
      Some((host, Some(port)))
    }
    None => None
  }
}

///|
/// Split a raw request target into `(path, query_string)` at the first `'?'`.
fn split_query(raw : String) -> (String, String) {
  let n = raw.length()
  for i = 0; i < n; i = i + 1 {
    if raw[i] == '?' {
      return (raw[0:i].to_owned(), raw[i + 1:n].to_owned())
    }
  }
  (raw, "")
}

///|
/// Whether the served-request count has reached `--limit-max-requests`.
fn over_request_limit(served : Int32, limit : Int32?) -> Bool {
  match limit {
    Some(n) => served >= n
    None => false
  }
}

///|
/// Serve a moonasgi ASGI application over native HTTP/1.1 + HTTP/2 + WebSocket.
pub async fn serve(
  app : @moonasgi.AsgiApp,
  host~ : String = "127.0.0.1",
  port~ : Int32 = @config.port,
  backlog~ : Int32 = 2048,
  listening? : Listening,
) -> Unit {
  serve_config(app, @config.Config::new(host~, port~, backlog~), listening?)
}

///|
/// Serve a moonasgi ASGI application under an explicit `Config`.
pub async fn serve_config(
  app : @moonasgi.AsgiApp,
  config : @config.Config,
  listening? : Listening,
) -> Unit {
  run(app, config, ShutdownHandle::new(), None, Both, listening?)
}
