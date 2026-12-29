// CLI argument parsing into `Plan` and `Config`.

///|
/// What a parsed command line says to do.
pub(all) struct Plan {
  config : @mooncat.Config
  tls : @mooncat.TlsCert?
  h2c : Bool
  http3 : Bool
  suites : Array[@record.Suite]?
  suites12 : Array[@record.Suite12]?
}

///|
/// Read a command line into a `Plan`, starting from `base` and overriding only
/// what was given.
pub fn parse(
  argv : ArrayView[String],
  base~ : @mooncat.Config = @mooncat.Config::new(),
) -> Plan raise {
  let got = command().parse(argv~)
  for one in refused {
    let given = if one.1 {
      got.values.get(one.0) is Some(_)
    } else {
      got.flags.get(one.0) is Some(_)
    }
    if given {
      raise Unsupported(flag="--" + one.0, why=one.2)
    }
  }
  let config = fold(got, base)
  let tls = certificate(got)
  let h2c = got.flags.get("h2c") is Some(true)
  let http3 = got.flags.get("http3") is Some(true)
  if http3 && tls is None {
    raise Unsupported(
      flag="--http3",
      why="QUIC needs --ssl-certfile or --ssl-pkcs12",
    )
  }
  let (suites, suites12) = match reading(got, "ssl-ciphers") {
    Some(text) => cipher_list(text)
    None => (None, None)
  }
  { config, tls, h2c, http3, suites, suites12, }
}

///|
fn fold(
  got : @argparse.Matches,
  base : @mooncat.Config,
) -> @mooncat.Config raise Refused {
  let seconds = (_flag : String, value : Int32) => value * 1000
  {
    ..base,
    host: word(got, "host", base.host),
    port: count(got, "port", base.port),
    backlog: count(got, "backlog", base.backlog),
    workers: count(got, "workers", base.workers),
    root_path: word(got, "root-path", base.root_path),
    dual_stack: switched(got, "dual_stack", base.dual_stack),
    reuse_addr: switched(got, "reuse_addr", base.reuse_addr),
    date_header: switched(got, "date_header", base.date_header),
    cleartext: switched(got, "cleartext", base.cleartext),
    proxy_headers: switched(got, "proxy_headers", base.proxy_headers),
    proxy_protocol: match reading(got, "proxy-protocol") {
      Some("off") => Off
      Some("v1") => V1
      Some("v2") => V2
      Some("auto") => Auto
      Some(other) =>
        raise Value(
          flag="--proxy-protocol",
          got=other,
          want="off, v1, v2 or auto",
        )
      None => base.proxy_protocol
    },
    server_headers: if switched(
        got,
        "server_header",
        base.server_headers.length() > 0,
      ) {
      base.server_headers
    } else {
      Map([])
    },
    limit_concurrency: maybe(got, "limit-concurrency", base.limit_concurrency),
    limit_max_requests: maybe(
      got,
      "limit-max-requests",
      base.limit_max_requests,
    ),
    max_connections: maybe(got, "max-connections", base.max_connections),
    graceful_timeout: match reading(got, "timeout-graceful-shutdown") {
      Some(text) =>
        Some(
          seconds(
            "--timeout-graceful-shutdown",
            number("--timeout-graceful-shutdown", text),
          ),
        )
      None => base.graceful_timeout
    },
    timeout_keep_alive: match reading(got, "timeout-keep-alive") {
      Some(text) =>
        seconds("--timeout-keep-alive", number("--timeout-keep-alive", text))
      None => base.timeout_keep_alive
    },
    max_head_size: count(
      got,
      "h11-max-incomplete-event-size",
      base.max_head_size,
    ),
    forwarded_allow_ips: match reading(got, "forwarded-allow-ips") {
      Some(text) => commas(text)
      None => base.forwarded_allow_ips
    },
    ws: {
      max_size: count(got, "ws-max-size", base.ws.max_size),
      max_queue: count(got, "ws-max-queue", base.ws.max_queue),
      ping_interval: pause(got, "ws-ping-interval", base.ws.ping_interval),
      ping_timeout: pause(got, "ws-ping-timeout", base.ws.ping_timeout),
      deflate: match reading(got, "ws-per-message-deflate") {
        Some("true") => true
        Some("false") => false
        Some(other) =>
          raise Value(
            flag="--ws-per-message-deflate",
            got=other,
            want="true or false",
          )
        None => base.ws.deflate
      },
    },
    lifespan: match reading(got, "lifespan") {
      Some("auto") => Auto
      Some("on") => On
      Some("off") => Off
      Some(other) =>
        raise Value(flag="--lifespan", got=other, want="auto, on or off")
      None => base.lifespan
    },
    early_data: match reading(got, "early-data") {
      Some("accept") => @mooncat.EarlyData::Accept
      Some("safe-only") => @mooncat.EarlyData::SafeOnly
      Some("refuse") => @mooncat.EarlyData::Refuse
      Some("off") => @mooncat.EarlyData::Off
      Some(other) =>
        raise Value(
          flag="--early-data",
          got=other,
          want="accept, safe-only, refuse or off",
        )
      None => base.early_data
    },
    logger: logger(got, base.logger),
  }
}

///|
fn certificate(got : @argparse.Matches) -> @mooncat.TlsCert? raise Refused {
  let cert = reading(got, "ssl-certfile")
  let key = reading(got, "ssl-keyfile")
  let pfx = reading(got, "ssl-pkcs12")
  let password = reading(got, "ssl-keyfile-password")
  match (cert, key, pfx) {
    (None, None, None) => {
      if password is Some(_) {
        raise Partial(flag="--ssl-keyfile-password", needs="--ssl-keyfile")
      }
      None
    }
    (None, None, Some(file)) =>
      Some(@mooncat.TlsCert::pkcs12(file, password=password.unwrap_or("")))
    (Some(_), _, Some(_)) | (_, Some(_), Some(_)) =>
      raise Unsupported(
        flag="--ssl-pkcs12",
        why="the PKCS#12 file holds the chain and the key; leave out --ssl-certfile and --ssl-keyfile",
      )
    (Some(_), None, None) =>
      raise Partial(flag="--ssl-certfile", needs="--ssl-keyfile")
    (None, Some(_), None) =>
      raise Partial(flag="--ssl-keyfile", needs="--ssl-certfile")
    (Some(cert), Some(key), None) =>
      Some(@mooncat.TlsCert::pem(cert, key, password?))
  }
}

///|
fn logger(
  got : @argparse.Matches,
  base : @mooncat.Logger,
) -> @mooncat.Logger raise Refused {
  let level = reading(got, "log-level")
  let access = got.flags.get("access_log")
  if level is None && access is None {
    return base
  }
  let level = match level {
    Some(text) => speech(text)
    None => @moonlog.info
  }
  @mooncat.Logger::new(
    level~,
    access=match access {
      Some(access) => access
      None => true
    },
  )
}

///|
fn speech(text : String) -> @moonlog.Level raise Refused {
  match text {
    "trace" => @moonlog.trace
    "debug" => @moonlog.debug
    "info" => @moonlog.info
    "warning" => @moonlog.warn
    "error" => @moonlog.error
    "critical" => @moonlog.fatal
    other =>
      raise Value(
        flag="--log-level",
        got=other,
        want="trace, debug, info, warning, error or critical",
      )
  }
}

///|
fn reading(got : @argparse.Matches, name : String) -> String? {
  match got.values.get(name) {
    Some(values) => if values.length() > 0 { Some(values[0]) } else { None }
    None => None
  }
}

///|
fn pause(
  got : @argparse.Matches,
  name : String,
  fallback : Int32?,
) -> Int32? raise Refused {
  match reading(got, name) {
    Some(text) =>
      match number("--" + name, text) {
        0 => None
        seconds => Some(seconds * 1000)
      }
    None => fallback
  }
}

///|
fn cipher_list(
  text : String,
) -> (Array[@record.Suite]?, Array[@record.Suite12]?) raise Refused {
  let suites : Array[@record.Suite] = []
  let suites12 : Array[@record.Suite12] = []
  for name in text.split(":") {
    match name.to_owned() {
      "TLS_AES_128_GCM_SHA256" => suites.push(Aes128Gcm)
      "TLS_AES_256_GCM_SHA384" => suites.push(Aes256Gcm)
      "TLS_CHACHA20_POLY1305_SHA256" => suites.push(ChaCha20Poly1305)
      other =>
        if @record.all12.filter(s => s.name() == other) is [suite] {
          suites12.push(suite)
        } else {
          raise Value(
            flag="--ssl-ciphers",
            got=other,
            want="a TLS 1.3 or 1.2 suite by its IANA name",
          )
        }
    }
  }
  (
    if suites.is_empty() {
      None
    } else {
      Some(suites)
    },
    if suites12.is_empty() {
      None
    } else {
      Some(suites12)
    },
  )
}

///|
fn word(got : @argparse.Matches, name : String, fallback : String) -> String {
  match reading(got, name) {
    Some(text) => text
    None => fallback
  }
}

///|
fn count(
  got : @argparse.Matches,
  name : String,
  fallback : Int32,
) -> Int32 raise Refused {
  match reading(got, name) {
    Some(text) => number("--" + name, text)
    None => fallback
  }
}

///|
fn maybe(
  got : @argparse.Matches,
  name : String,
  fallback : Int32?,
) -> Int32? raise Refused {
  match reading(got, name) {
    Some(text) => Some(number("--" + name, text))
    None => fallback
  }
}

///|
fn switched(got : @argparse.Matches, name : String, fallback : Bool) -> Bool {
  match got.flags.get(name) {
    Some(value) => value
    None => fallback
  }
}

///|
fn number(flag : String, text : String) -> Int32 raise Refused {
  guard text.length() > 0 else { raise Value(flag~, got=text, want="a number") }
  let mut value = 0
  for i = 0; i < text.length(); i = i + 1 {
    let c = text[i].to_int()
    guard c >= 0x30 && c <= 0x39 else {
      raise Value(flag~, got=text, want="a number")
    }
    value = value * 10 + (c - 0x30)
  }
  value
}

///|
fn commas(text : String) -> Array[String] {
  let out = []
  let piece = StringBuilder()
  for i = 0; i < text.length(); i = i + 1 {
    let c = text[i].to_int()
    if c == 0x2C {
      let one = piece.to_string()
      if one.length() > 0 {
        out.push(one)
      }
      piece.reset()
    } else if c != 0x20 {
      piece.write_char(c.unsafe_to_char())
    }
  }
  let one = piece.to_string()
  if one.length() > 0 {
    out.push(one)
  }
  out
}
