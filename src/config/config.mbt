///|
/// The WebSocket knobs uvicorn exposes (`--ws-max-size`, `--ws-max-queue`, `--ws-ping-interval`,
/// `--ws-ping-timeout`, `--ws-per-message-deflate`), with its defaults.
pub(all) struct WsConfig {
  max_size : Int32
  max_queue : Int32
  ping_interval : Int32?
  ping_timeout : Int32?
  deflate : Bool
}

///|
/// How many received messages wait for the application (uvicorn's `--ws-max-queue`).
pub let ws_max_queue : Int32 = 32

///|
/// The milliseconds between pings, and the wait for a pong (uvicorn's 20 seconds each).
pub let ws_ping : Int32 = 20000

///|
/// A `WsConfig` from uvicorn's defaults, `max_size` its 16 MiB.
pub fn WsConfig::new(
  max_size~ : Int32 = @ws.limit,
  max_queue~ : Int32 = ws_max_queue,
  ping_interval~ : Int32? = Some(ws_ping),
  ping_timeout~ : Int32? = Some(ws_ping),
  deflate~ : Bool = true,
) -> WsConfig {
  { max_size, max_queue, ping_interval, ping_timeout, deflate, }
}

///|
/// How the server runs the lifespan protocol (← uvicorn's `--lifespan`).
#derive(Eq, Debug)
pub(all) enum Lifespan {
  /// Run it, and carry on without it when the application fails on the lifespan scope.
  Auto
  /// Run it, and refuse to start when the application fails on it.
  On
  /// Do not run it.
  Off
}

///|
pub extend Lifespan with Eq::{equal, not_equal}

///|
pub extend Lifespan with Debug::{to_repr}

///|
/// What the server does with a request a client sent before its handshake had finished — early
/// data, in the TLS 1.3 and QUIC sense (RFC 8446 §4.2.10, RFC 9000 §12, RFC 8470).
#derive(Eq, Debug)
pub(all) enum EarlyData {
  /// Take it, and tell the application the request may be a replay. Explicit opt-in.
  Accept
  /// Accept safe methods (`GET`, `HEAD`, `OPTIONS`) only; answer `425 Too Early` otherwise.
  SafeOnly
  /// Answer `425 Too Early` and never run the application.
  Refuse
  /// Do not offer it: no ticket carries an allowance, so no client can send any.
  Off
}

///|
pub extend EarlyData with Eq::{equal, not_equal}

///|
pub extend EarlyData with Debug::{to_repr}

///|
/// Whether an HTTP method is safe to run in 0-RTT early data (RFC 8470 §3).
pub fn is_safe_method(verb : String) -> Bool {
  match verb {
    "GET" | "HEAD" | "OPTIONS" | "TRACE" => true
    _ => false
  }
}

///|
/// HAProxy PROXY Protocol acceptance mode on a TCP listener.
#derive(Eq, Debug)
pub(all) enum ProxyProtocol {
  /// Do not parse PROXY headers.
  Off
  /// Require PROXY Protocol v1 (text line).
  V1
  /// Require PROXY Protocol v2 (binary header + TLV).
  V2
  /// Auto-detect v1 or v2 on trusted peers.
  Auto
}

///|
pub extend ProxyProtocol with Eq::{equal, not_equal}

///|
pub extend ProxyProtocol with Debug::{to_repr}

///|
/// How much a client may send in 0-RTT under one ticket, in bytes (16 KiB).
pub let early_data_size : Int32 = 16384

///|
/// The HTTP/2 knobs.
pub(all) struct H2Config {
  max_streams : Int32
  max_header_list : Int32
  max_frame : Int32
  window : Int32
  connection_window : Int32
  enable_connect_protocol : Bool
}

///|
/// A `H2Config` with every field at its default.
pub fn H2Config::new(
  max_streams~ : Int32 = 100,
  max_header_list~ : Int32 = 1 << 16,
  max_frame~ : Int32 = 1 << 14,
  window~ : Int32 = 1 << 20,
  connection_window~ : Int32 = 1 << 20,
  enable_connect_protocol~ : Bool = true,
) -> H2Config {
  {
    max_streams,
    max_header_list,
    max_frame,
    window,
    connection_window,
    enable_connect_protocol,
  }
}

///|
/// The HTTP/3 and WebTransport knobs.
pub(all) struct H3Config {
  qpack_table_capacity : UInt64
  qpack_blocked_streams : UInt64
  max_field_section_size : UInt64
  max_streams : UInt64
  enable_connect_protocol : Bool
  enable_webtransport : Bool
  enable_datagram : Bool
  high_water : UInt64
  frame_size : Int32
}

///|
/// Default HTTP/3 configuration preset.
pub fn H3Config::new(
  qpack_table_capacity~ : UInt64 = 0UL,
  qpack_blocked_streams~ : UInt64 = 0UL,
  max_field_section_size~ : UInt64 = 16384UL,
  max_streams~ : UInt64 = 100UL,
  enable_connect_protocol~ : Bool = true,
  enable_webtransport~ : Bool = true,
  enable_datagram~ : Bool = true,
  high_water~ : UInt64 = 65536UL,
  frame_size~ : Int32 = 16384,
) -> H3Config {
  {
    qpack_table_capacity,
    qpack_blocked_streams,
    max_field_section_size,
    max_streams,
    enable_connect_protocol,
    enable_webtransport,
    enable_datagram,
    high_water,
    frame_size,
  }
}

///|
/// Server configuration (← uvicorn `Config`): the bind address, limits, TLS/proxy knobs.
pub(all) struct Config {
  host : String
  port : Int32
  backlog : Int32
  dual_stack : Bool
  reuse_addr : Bool
  server_headers : Map[String, String]
  max_connections : Int32?
  allow_failure : Bool
  graceful_timeout : Int32?
  root_path : String
  logger : Logger
  timeout_keep_alive : Int32
  timeout_handshake : Int32
  limit_max_requests : Int32?
  limit_concurrency : Int32?
  max_head_size : Int32
  date_header : Bool
  proxy_headers : Bool
  proxy_protocol : ProxyProtocol
  forwarded_allow_ips : Array[String]
  ws : WsConfig
  h2 : H2Config
  h3 : H3Config
  lifespan : Lifespan
  cleartext : Bool
  workers : Int32
  early_data : EarlyData
  early_data_size : Int32
}

///|
/// Preferred name for `Config` across the stack.
pub type ServerConfig = Config

///|
/// The default port for the TCP and UDP serving entry points.
pub let port : Int32 = 12000

///|
/// Build a `Config` with defaults aligned to port `12000`.
pub fn Config::new(
  host~ : String = "127.0.0.1",
  port~ : Int32 = port,
  backlog~ : Int32 = 2048,
  dual_stack~ : Bool = false,
  reuse_addr~ : Bool = true,
  server_headers~ : Map[String, String] = Map([("server", "mooncat")]),
  max_connections? : Int32,
  allow_failure~ : Bool = true,
  graceful_timeout? : Int32,
  root_path~ : String = "",
  logger~ : Logger = Logger::new(),
  timeout_keep_alive~ : Int32 = 5000,
  timeout_handshake~ : Int32 = 60000,
  limit_max_requests? : Int32,
  limit_concurrency? : Int32,
  max_head_size~ : Int32 = 16 * 1024,
  date_header~ : Bool = true,
  proxy_headers~ : Bool = true,
  proxy_protocol~ : ProxyProtocol = Off,
  forwarded_allow_ips~ : Array[String] = ["127.0.0.1"],
  ws~ : WsConfig = WsConfig::new(),
  h2~ : H2Config = H2Config::new(),
  h3~ : H3Config = H3Config::new(),
  lifespan~ : Lifespan = Auto,
  cleartext~ : Bool = true,
  workers~ : Int32 = 1,
  early_data~ : EarlyData = Off,
  early_data_size~ : Int32 = early_data_size,
) -> Config {
  {
    host,
    port,
    backlog,
    dual_stack,
    reuse_addr,
    server_headers,
    max_connections,
    allow_failure,
    graceful_timeout,
    root_path,
    logger,
    timeout_keep_alive,
    timeout_handshake,
    limit_max_requests,
    limit_concurrency,
    max_head_size,
    date_header,
    proxy_headers,
    proxy_protocol,
    forwarded_allow_ips,
    ws,
    h2,
    h3,
    lifespan,
    cleartext,
    workers,
    early_data,
    early_data_size,
  }
}

///|
/// The `host:port` string used to resolve the listen address.
pub fn Config::bind(self : Config) -> String {
  "\{self.host}:\{self.port}"
}

///|
/// Default server configuration preset.
pub let config : Config = Config::new()
