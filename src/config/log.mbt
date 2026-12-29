// Logging, in the shape of uvicorn's two loggers (`uvicorn.error` and
// `uvicorn.access`), with an open `AccessFormatter` seam supporting combined
// text lines and structured JSON output.

///|
/// Structured metadata for one completed request access log entry.
pub(all) struct AccessRecord {
  client : String
  verb : String
  target : String
  http_version : String
  status : Int32
  latency_ms : Int64
  bytes_in : Int64
  bytes_out : Int64
  protocol : String
  cipher_suite : Int32?
  early_data : Bool
  request_id : String?
}

///|
/// Construct an `AccessRecord` with optional telemetry fields defaulted.
pub fn AccessRecord::new(
  client : String,
  verb : String,
  target : String,
  http_version : String,
  status : Int32,
  latency_ms~ : Int64 = 0L,
  bytes_in~ : Int64 = 0L,
  bytes_out~ : Int64 = 0L,
  protocol~ : String = "h1",
  cipher_suite? : Int32,
  early_data~ : Bool = false,
  request_id? : String,
) -> AccessRecord {
  {
    client,
    verb,
    target,
    http_version,
    status,
    latency_ms,
    bytes_in,
    bytes_out,
    protocol,
    cipher_suite,
    early_data,
    request_id,
  }
}

///|
/// Open seam for formatting per-request access log lines.
pub(open) trait AccessFormatter {
  fn format(Self, AccessRecord) -> String
}

///|
/// Uvicorn-style combined access line formatter.
pub struct CombinedFormatter {
  _unit : Unit
}

///|
pub fn CombinedFormatter::new() -> CombinedFormatter {
  { _unit: (), }
}

///|
pub impl AccessFormatter for CombinedFormatter with fn format(_self, rec) {
  rec.client +
  " - \"" +
  rec.verb +
  " " +
  rec.target +
  " HTTP/" +
  rec.http_version +
  "\" " +
  rec.status.to_string() +
  " " +
  reason(rec.status)
}

///|
pub extend CombinedFormatter with AccessFormatter::{format}

///|
/// Structured JSON access log formatter backed by `@moonjson`.
pub struct JsonFormatter {
  _unit : Unit
}

///|
pub fn JsonFormatter::new() -> JsonFormatter {
  { _unit: (), }
}

///|
pub impl AccessFormatter for JsonFormatter with fn format(_self, rec) {
  let obj : Map[String, Json] = Map([
    ("client", Json::string(rec.client)),
    ("method", Json::string(rec.verb)),
    ("target", Json::string(rec.target)),
    ("http_version", Json::string(rec.http_version)),
    ("status", Json::number(rec.status.to_double())),
    ("latency_ms", Json::number(rec.latency_ms.to_double())),
    ("bytes_in", Json::number(rec.bytes_in.to_double())),
    ("bytes_out", Json::number(rec.bytes_out.to_double())),
    ("protocol", Json::string(rec.protocol)),
    ("early_data", Json::boolean(rec.early_data)),
  ])
  if rec.cipher_suite is Some(s) {
    obj["cipher_suite"] = Json::number(s.to_double())
  }
  if rec.request_id is Some(id) {
    obj["request_id"] = Json::string(id)
  }
  @moonjson.dumps(Json::object(obj))
}

///|
pub extend JsonFormatter with AccessFormatter::{format}

///|
/// How much the server says, and where it goes.
pub struct Logger {
  out : @moonlog.Logger
  access : Bool
  formatter : &AccessFormatter
}

///|
/// A logger printing to stdout at `level`, with the access log on.
pub fn Logger::new(
  level~ : @moonlog.Level = @moonlog.info,
  access~ : Bool = true,
  write~ : (String) -> Unit = line => println(line),
  formatter~ : &AccessFormatter = CombinedFormatter::new(),
) -> Logger {
  let hub = @moonlog.Hub::new(profile=Python, filter=@moonlog.Filter::at(level))
  let line = @moonlog.Pattern::parse("{level}:     {msg}") catch {
    _ => abort("the uvicorn line pattern does not parse")
  }
  ignore(
    hub.add(
      @moonlog.Slot::new(@moonlog.Lines::new(write), name="uvicorn").layout(
        line,
      ),
    ),
  ) catch {
    _ => abort("a fresh hub refused its one slot")
  }
  { out: hub.logger("uvicorn.error"), access, formatter, }
}

///|
/// Return a copy of this logger using a custom `AccessFormatter`.
pub fn Logger::with_formatter(
  self : Logger,
  formatter : &AccessFormatter,
) -> Logger {
  { ..self, formatter, }
}

///|
/// A logger that says nothing.
pub fn Logger::silent() -> Logger {
  {
    out: @moonlog.Hub::new(filter=@moonlog.Filter::off()).logger(
      "uvicorn.error",
    ),
    access: false,
    formatter: CombinedFormatter::new(),
  }
}

///|
/// Whether a line at `level` would be written.
pub fn Logger::enabled(self : Logger, level : @moonlog.Level) -> Bool {
  self.out.enabled(level)
}

///|
/// Write one server-lifecycle line.
pub fn Logger::log(
  self : Logger,
  level : @moonlog.Level,
  message : String,
) -> Unit {
  self.out.log(level, message)
}

///|
/// Write one structured access log record.
pub fn Logger::access_record(self : Logger, record : AccessRecord) -> Unit {
  if self.access {
    self.out.info(self.formatter.format(record))
  }
}

///|
/// Write the one-line-per-request access log.
pub fn Logger::access_line(
  self : Logger,
  client : String,
  verb : String,
  target : String,
  http_version : String,
  status : Int32,
) -> Unit {
  if self.access {
    self.access_record(
      AccessRecord::new(client, verb, target, http_version, status),
    )
  }
}

///|
/// The reason phrase an access line pairs with a status.
pub fn reason(code : Int32) -> String {
  match code {
    100 => "Continue"
    101 => "Switching Protocols"
    103 => "Early Hints"
    200 => "OK"
    201 => "Created"
    204 => "No Content"
    301 => "Moved Permanently"
    302 => "Found"
    304 => "Not Modified"
    400 => "Bad Request"
    401 => "Unauthorized"
    403 => "Forbidden"
    404 => "Not Found"
    405 => "Method Not Allowed"
    425 => "Too Early"
    500 => "Internal Server Error"
    503 => "Service Unavailable"
    _ => ""
  }
}
