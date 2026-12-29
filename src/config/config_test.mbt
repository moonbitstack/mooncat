///|
/// A replayable request is not taken by accident: HTTP/3 on its own offers no early data, and
/// only an explicit policy puts an allowance in a ticket.
test "early data is off unless it is switched on" {
  assert_eq(@config.Config::new().early_data, @config.EarlyData::Off)
  assert_eq(@config.Config::new().early_data_size, @config.early_data_size)
  assert_eq(@config.early_data_size, 16384)
}

///|
test "every early data policy can be named" {
  assert_eq(
    @config.Config::new(early_data=@config.EarlyData::Accept).early_data,
    @config.EarlyData::Accept,
  )
  assert_eq(
    @config.Config::new(early_data=@config.EarlyData::Refuse).early_data,
    @config.EarlyData::Refuse,
  )
  assert_eq(
    @config.Config::new(early_data=@config.EarlyData::Off).early_data,
    @config.EarlyData::Off,
  )
}

///|
test "the allowance and the policy are independent" {
  let config = @config.Config::new(
    early_data=@config.EarlyData::Accept,
    early_data_size=4096,
  )
  assert_eq(config.early_data, @config.EarlyData::Accept)
  assert_eq(config.early_data_size, 4096)
  let config = @config.Config::new(early_data_size=4096)
  assert_eq(config.early_data, @config.EarlyData::Off)
  assert_eq(config.early_data_size, 4096)
}

///|
test "the other defaults are unchanged by the early data default" {
  let config = @config.Config::new()
  assert_eq(config.port, @config.port)
  assert_eq(config.host, "127.0.0.1")
  assert_eq(config.cleartext, true)
  assert_eq(config.workers, 1)
  assert_eq(config.lifespan, @config.Lifespan::Auto)
}

///|
test "config merge and schema via moonknob" {
  let base_port = @config.port
  let extra_port = base_port + 1000
  let base = @config.Config::new(port=base_port)
  let extra = @config.Config::new(port=extra_port, early_data=@config.SafeOnly)
  let merged = base.merge(extra)
  assert_eq(merged.port, extra_port)
  assert_eq(merged.early_data, @config.SafeOnly)
  let schema = @config.Config::schema()
  assert_true(schema.contains("port"))
  assert_true(schema.contains("early_data"))
  assert_true(schema.contains("proxy_protocol"))
}

///|
test "access formatters emit combined and valid JSON lines" {
  let rec = @config.AccessRecord::new(
    "198.51.100.10:5000",
    "GET",
    "/health",
    "2",
    200,
    latency_ms=12L,
    protocol="h2",
    early_data=true,
  )
  let line = @config.CombinedFormatter::new().format(rec)
  assert_true(line.contains("\"GET /health HTTP/2\" 200 OK"))
  let json = @config.JsonFormatter::new().format(rec)
  assert_true(json.contains("\"method\":\"GET\""))
  assert_true(json.contains("\"protocol\":\"h2\""))
  assert_true(json.contains("\"early_data\":true"))
}
