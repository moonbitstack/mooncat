// CLI flag and option grammar definition.

///|
/// The command line, as `argparse` describes it.
pub fn command(version~ : String = "0.26.1") -> @argparse.Command {
  let flags = [
    @argparse.FlagArg::FlagArg(
      "date_header",
      long="date-header",
      negatable=true,
      about="stamp a Date header on every response",
    ),
    @argparse.FlagArg::FlagArg(
      "server_header",
      long="server-header",
      negatable=true,
      about="stamp a Server header",
    ),
    @argparse.FlagArg::FlagArg(
      "proxy_headers",
      long="proxy-headers",
      negatable=true,
      about="believe X-Forwarded-* from the allowed peers",
    ),
    @argparse.FlagArg::FlagArg(
      "access_log",
      long="access-log",
      negatable=true,
      about="log one line per request",
    ),
    @argparse.FlagArg::FlagArg(
      "reuse_addr",
      long="reuse-addr",
      negatable=true,
      about="set SO_REUSEADDR on the listener",
    ),
    @argparse.FlagArg::FlagArg(
      "dual_stack",
      long="dual-stack",
      about="accept IPv4 and IPv6 on one socket",
    ),
    @argparse.FlagArg::FlagArg(
      "cleartext",
      long="cleartext",
      negatable=true,
      about="serve the clear beside TLS on the TLS port",
    ),
    @argparse.FlagArg::FlagArg(
      "h2c",
      long="h2c",
      about="speak HTTP/2 in the clear instead of HTTP/1.1",
    ),
    @argparse.FlagArg::FlagArg(
      "http3",
      long="http3",
      about="serve HTTP/3 on UDP beside HTTPS, on the same port",
    ),
  ]
  for one in refused {
    if !one.1 {
      flags.push(@argparse.FlagArg::FlagArg(one.0, long=one.0, hidden=true))
    }
  }
  let options = [
    text("host", "address to bind", env="MOONCAT_HOST"),
    text("port", "port to bind", env="MOONCAT_PORT"),
    text("backlog", "listen backlog (recorded, not applied)"),
    text("workers", "processes to serve from (Linux)", env="WEB_CONCURRENCY"),
    text("root-path", "path prefix something in front has stripped"),
    text("limit-concurrency", "refuse with 503 above this many in flight"),
    text("limit-max-requests", "stop serving after this many requests"),
    text("max-connections", "make a client wait above this many connections"),
    text("timeout-keep-alive", "seconds an idle keep-alive connection is held"),
    text("timeout-graceful-shutdown", "seconds to wait for requests to drain"),
    text("h11-max-incomplete-event-size", "bytes a request head may reach"),
    text(
      "forwarded-allow-ips", "comma-separated peers whose forwarded headers count",
    ),
    text("proxy-protocol", "off, v1, v2 or auto: HAProxy PROXY Protocol mode"),
    text("log-level", "trace, debug, info, warning, error or critical"),
    text("ws-max-size", "bytes a WebSocket message may reach"),
    text("ws-max-queue", "WebSocket messages waiting for the application"),
    text(
      "ws-ping-interval", "seconds between keepalive pings; 0 turns them off",
    ),
    text("ws-ping-timeout", "seconds a pong may take; 0 waits for ever"),
    text(
      "ws-per-message-deflate", "accept WebSocket compression: true or false",
    ),
    text("lifespan", "auto, on or off"),
    text(
      "early-data", "accept, safe-only, refuse or off: what a request sent in 0-RTT gets",
    ),
    text("ssl-certfile", "PEM certificate; serves HTTPS"),
    text("ssl-keyfile", "PEM private key; serves HTTPS"),
    text("ssl-keyfile-password", "password of the key file or the PKCS#12 file"),
    text(
      "ssl-pkcs12", "PKCS#12 file (.p12, .pfx) holding the chain and the key; serves HTTPS",
    ),
    text(
      "ssl-ciphers", "TLS 1.3 and 1.2 suites to accept by IANA name, colon-separated, best first",
    ),
  ]
  for one in refused {
    if one.1 {
      options.push(
        @argparse.OptionArg::OptionArg(one.0, long=one.0, hidden=true),
      )
    }
  }
  @argparse.Command::Command(
    "mooncat",
    about="Serve an ASGI application over HTTP/1.1, HTTP/2, HTTPS or HTTP/3.",
    version~,
    flags~,
    options~,
  )
}

///|
fn text(
  name : String,
  about : String,
  env~ : String = "",
) -> @argparse.OptionArg {
  if env == "" {
    @argparse.OptionArg::OptionArg(name, long=name, about~)
  } else {
    @argparse.OptionArg::OptionArg(name, long=name, about~, env~)
  }
}
