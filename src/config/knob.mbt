// `@moonknob` three-layer merge and schema metadata for `ServerConfig`.

///|
/// Merge `extra` onto `self` using `@moonknob.Merge` (`Preset < ServerConfig < Flat`).
pub fn Config::merge(
  self : Config,
  extra : Config,
  wins~ : @moonknob.Wins = @moonknob.Wins::Extra,
) -> Config {
  let m = @moonknob.Merge::new(wins)
  {
    ..self,
    host: m.pick("host", self.host, Some(extra.host)),
    port: m.pick("port", self.port, Some(extra.port)),
    backlog: m.pick("backlog", self.backlog, Some(extra.backlog)),
    dual_stack: m.pick("dual_stack", self.dual_stack, Some(extra.dual_stack)),
    reuse_addr: m.pick("reuse_addr", self.reuse_addr, Some(extra.reuse_addr)),
    server_headers: m.union(self.server_headers, extra.server_headers),
    max_connections: m.pick(
      "max_connections",
      self.max_connections,
      Some(extra.max_connections),
    ),
    allow_failure: m.pick(
      "allow_failure",
      self.allow_failure,
      Some(extra.allow_failure),
    ),
    graceful_timeout: m.pick(
      "graceful_timeout",
      self.graceful_timeout,
      Some(extra.graceful_timeout),
    ),
    root_path: m.pick("root_path", self.root_path, Some(extra.root_path)),
    timeout_keep_alive: m.pick(
      "timeout_keep_alive",
      self.timeout_keep_alive,
      Some(extra.timeout_keep_alive),
    ),
    timeout_handshake: m.pick(
      "timeout_handshake",
      self.timeout_handshake,
      Some(extra.timeout_handshake),
    ),
    limit_max_requests: m.pick(
      "limit_max_requests",
      self.limit_max_requests,
      Some(extra.limit_max_requests),
    ),
    limit_concurrency: m.pick(
      "limit_concurrency",
      self.limit_concurrency,
      Some(extra.limit_concurrency),
    ),
    max_head_size: m.pick(
      "max_head_size",
      self.max_head_size,
      Some(extra.max_head_size),
    ),
    date_header: m.pick(
      "date_header",
      self.date_header,
      Some(extra.date_header),
    ),
    proxy_headers: m.pick(
      "proxy_headers",
      self.proxy_headers,
      Some(extra.proxy_headers),
    ),
    proxy_protocol: m.pick(
      "proxy_protocol",
      self.proxy_protocol,
      Some(extra.proxy_protocol),
    ),
    lifespan: m.pick("lifespan", self.lifespan, Some(extra.lifespan)),
    cleartext: m.pick("cleartext", self.cleartext, Some(extra.cleartext)),
    workers: m.pick("workers", self.workers, Some(extra.workers)),
    early_data: m.pick("early_data", self.early_data, Some(extra.early_data)),
    early_data_size: m.pick(
      "early_data_size",
      self.early_data_size,
      Some(extra.early_data_size),
    ),
  }
}

///|
/// Return the `@moonknob.KnobSchema` describing `ServerConfig` fields.
pub fn Config::schema() -> @moonknob.KnobSchema {
  @moonknob.KnobSchema::new([
    @moonknob.KnobMeta::new(
      "host",
      type_name="String",
      default_repr="\"127.0.0.1\"",
      doc="Bind address",
    ),
    @moonknob.KnobMeta::new(
      "port",
      type_name="Int32",
      default_repr="12000",
      doc="TCP/UDP bind port",
    ),
    @moonknob.KnobMeta::new(
      "workers",
      type_name="Int32",
      default_repr="1",
      doc="Worker process count",
    ),
    @moonknob.KnobMeta::new(
      "early_data",
      type_name="EarlyData",
      default_repr="Off",
      doc="RFC 8470 0-RTT policy",
    ),
    @moonknob.KnobMeta::new(
      "proxy_protocol",
      type_name="ProxyProtocol",
      default_repr="Off",
      doc="HAProxy PROXY Protocol mode",
    ),
    @moonknob.KnobMeta::new(
      "lifespan",
      type_name="Lifespan",
      default_repr="Auto",
      doc="ASGI lifespan protocol mode",
    ),
  ])
}
