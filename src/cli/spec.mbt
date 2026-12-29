// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Outcome of parsing a command line with [`parse_spec`]: a resolved [`Plan`],
/// or the rendered help/version text from `mooncli`.
pub(all) enum CliOutcome {
  Run(Plan)
  Help(String)
  Version(String)
}

///|
fn opt(
  name : String,
  about : String,
  env : String,
  short? : Char,
) -> @mooncli.OptSpec {
  @mooncli.OptSpec::of(name, short?, long=name, about~, env~, config_key=name)
}

///|
fn flg(name : String, about : String, env : String) -> @mooncli.FlagSpec {
  @mooncli.FlagSpec::of(name, long=name, about~, env~, config_key=name)
}

///|
/// Declarative `mooncli` specification for `mooncat` supporting layered
/// `Preset < Config < Env < Cli` resolution and shell completion generation.
pub fn cli_spec(version~ : String = "0.21.9") -> @mooncli.Spec {
  @mooncli.Spec::of(
    "mooncat",
    version~,
    about="Serve an ASGI application over HTTP/1.1, HTTP/2, HTTPS or HTTP/3.",
    flags=[
      flg("h2c", "speak HTTP/2 in the clear instead of HTTP/1.1", "MOONCAT_H2C"),
      flg(
        "http3", "serve HTTP/3 on UDP beside HTTPS, on the same port", "MOONCAT_HTTP3",
      ),
      flg(
        "dual-stack", "accept IPv4 and IPv6 on one socket", "MOONCAT_DUAL_STACK",
      ),
      flg(
        "reuse-addr", "set SO_REUSEADDR on the listener", "MOONCAT_REUSE_ADDR",
      ),
      flg(
        "date-header", "stamp a Date header on every response", "MOONCAT_DATE_HEADER",
      ),
      flg(
        "server-header", "stamp a Server header on every response", "MOONCAT_SERVER_HEADER",
      ),
      flg(
        "proxy-headers", "believe X-Forwarded-* from the allowed peers", "MOONCAT_PROXY_HEADERS",
      ),
      flg("access-log", "log one line per request", "MOONCAT_ACCESS_LOG"),
      flg(
        "cleartext", "serve the clear beside TLS on the TLS port", "MOONCAT_CLEARTEXT",
      ),
    ],
    options=[
      opt("host", "bind socket to this host", "MOONCAT_HOST", short='h'),
      opt("port", "bind socket to this port", "MOONCAT_PORT", short='p'),
      opt(
        "backlog", "maximum number of connections to hold in the kernel queue", "MOONCAT_BACKLOG",
      ),
      opt("workers", "number of worker processes", "MOONCAT_WORKERS", short='w'),
      opt(
        "root-path", "set the ASGI root_path for applications mounted behind a prefix",
        "MOONCAT_ROOT_PATH",
      ),
      opt(
        "log-level", "trace, debug, info, warning, error or critical", "MOONCAT_LOG_LEVEL",
      ),
      opt("ssl-certfile", "SSL certificate file (PEM)", "MOONCAT_SSL_CERTFILE"),
      opt("ssl-keyfile", "SSL key file (PEM)", "MOONCAT_SSL_KEYFILE"),
      opt(
        "ssl-keyfile-password", "passphrase for the SSL key or PKCS#12 file", "MOONCAT_SSL_KEYFILE_PASSWORD",
      ),
      opt(
        "ssl-pkcs12", "PKCS#12 bundle holding both the certificate and its key",
        "MOONCAT_SSL_PKCS12",
      ),
      opt(
        "ssl-ciphers", "TLS 1.3 and 1.2 suites to accept by IANA name, colon-separated",
        "MOONCAT_SSL_CIPHERS",
      ),
      opt(
        "timeout-keep-alive", "close an idle HTTP/1.1 connection after this many seconds",
        "MOONCAT_TIMEOUT_KEEP_ALIVE",
      ),
      opt(
        "timeout-graceful-shutdown", "seconds to wait for live requests to finish at shutdown",
        "MOONCAT_TIMEOUT_GRACEFUL_SHUTDOWN",
      ),
      opt(
        "limit-concurrency", "maximum number of connections or streams to accept at once",
        "MOONCAT_LIMIT_CONCURRENCY",
      ),
      opt(
        "limit-max-requests", "stop after this many requests have been handled",
        "MOONCAT_LIMIT_MAX_REQUESTS",
      ),
    ],
  )
}

///|
fn spec_int(
  resolved : @mooncli.Resolved,
  name : String,
  fallback : Int32,
) -> Int32 raise Refused {
  match resolved.get_string(name) {
    Some(text) => number("--" + name, text)
    None => fallback
  }
}

///|
fn spec_opt_int(
  resolved : @mooncli.Resolved,
  name : String,
  fallback : Int32?,
) -> Int32? raise Refused {
  match resolved.get_string(name) {
    Some(text) => Some(number("--" + name, text))
    None => fallback
  }
}

///|
fn spec_flag(
  resolved : @mooncli.Resolved,
  name : String,
  fallback : Bool,
) -> Bool {
  if resolved.layer_of(name) is Some(_) {
    resolved.flag(name)
  } else {
    fallback
  }
}

///|
fn spec_cert(resolved : @mooncli.Resolved) -> @mooncat.TlsCert? raise Refused {
  let cert = resolved.get_string("ssl-certfile")
  let key = resolved.get_string("ssl-keyfile")
  let pfx = resolved.get_string("ssl-pkcs12")
  let password = resolved.get_string("ssl-keyfile-password")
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
    (Some(c), Some(k), None) => Some(@mooncat.TlsCert::pem(c, k, password?))
  }
}

///|
/// Parse command-line arguments with layered `Config < Env < Cli` overrides over
/// `base`, returning [`CliOutcome`].
pub fn parse_spec(
  argv : ArrayView[String],
  env~ : Map[String, String] = Map([]),
  config~ : Map[String, String] = Map([]),
  base~ : @mooncat.Config = @mooncat.Config::new(),
) -> CliOutcome raise {
  let outcome = cli_spec().parse(argv, env~, config~)
  match outcome {
    Help(text) => Help(text)
    Complete(items) => Help(items.map(c => c.value).join("\n"))
    Version(text) => Version(text)
    Run(resolved) => {
      let tls = spec_cert(resolved)
      let h2c = spec_flag(resolved, "h2c", false)
      let http3 = spec_flag(resolved, "http3", false)
      if http3 && tls is None {
        raise Unsupported(
          flag="--http3",
          why="QUIC needs --ssl-certfile or --ssl-pkcs12",
        )
      }
      let (suites, suites12) = match resolved.get_string("ssl-ciphers") {
        Some(text) => cipher_list(text)
        None => (None, None)
      }
      let logger = match
        (resolved.get_string("log-level"), resolved.layer_of("access-log")) {
        (None, None) => base.logger
        (lvl, acc) => {
          let level = match lvl {
            Some(text) => speech(text)
            None => @moonlog.info
          }
          @mooncat.Logger::new(
            level~,
            access=if acc is Some(_) {
              resolved.flag("access-log")
            } else {
              true
            },
          )
        }
      }
      let config : @mooncat.Config = {
        ..base,
        host: resolved.get_string("host").unwrap_or(base.host),
        port: spec_int(resolved, "port", base.port),
        backlog: spec_int(resolved, "backlog", base.backlog),
        workers: spec_int(resolved, "workers", base.workers),
        root_path: resolved.get_string("root-path").unwrap_or(base.root_path),
        dual_stack: spec_flag(resolved, "dual-stack", base.dual_stack),
        reuse_addr: spec_flag(resolved, "reuse-addr", base.reuse_addr),
        date_header: spec_flag(resolved, "date-header", base.date_header),
        cleartext: spec_flag(resolved, "cleartext", base.cleartext),
        proxy_headers: spec_flag(resolved, "proxy-headers", base.proxy_headers),
        server_headers: if resolved.layer_of("server-header") is Some(_) &&
          !resolved.flag("server-header") {
          Map([])
        } else {
          base.server_headers
        },
        limit_concurrency: spec_opt_int(
          resolved,
          "limit-concurrency",
          base.limit_concurrency,
        ),
        limit_max_requests: spec_opt_int(
          resolved,
          "limit-max-requests",
          base.limit_max_requests,
        ),
        graceful_timeout: match
          resolved.get_string("timeout-graceful-shutdown") {
          Some(text) => Some(number("--timeout-graceful-shutdown", text) * 1000)
          None => base.graceful_timeout
        },
        timeout_keep_alive: match resolved.get_string("timeout-keep-alive") {
          Some(text) => number("--timeout-keep-alive", text) * 1000
          None => base.timeout_keep_alive
        },
        logger,
      }
      Run({ config, tls, h2c, http3, suites, suites12, })
    }
  }
}

///|
/// Generate shell completion script for `mooncat` CLI options.
pub fn completions(shell : @mooncli.Shell) -> String {
  @mooncli.complete(cli_spec(), shell)
}
