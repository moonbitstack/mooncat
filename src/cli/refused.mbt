// CLI refusal error type and unsupported uvicorn flag catalog.

///|
/// Why a command line was not accepted.
#derive(Eq, Debug)
pub(all) suberror Refused {
  Value(flag~ : String, got~ : String, want~ : String)
  Unsupported(flag~ : String, why~ : String)
  Partial(flag~ : String, needs~ : String)
}

///|
pub extend Refused with Eq::{equal, not_equal}

///|
pub extend Refused with Debug::{to_repr}

///|
pub extend Refused with Show::{to_string, output}

///|
pub impl Show for Refused with fn output(self, logger) {
  match self {
    Value(flag~, got~, want~) =>
      logger.write_string("\{flag} wants \{want}, got '\{got}'")
    Unsupported(flag~, why~) => logger.write_string("\{flag}: \{why}")
    Partial(flag~, needs~) => logger.write_string("\{flag} also needs \{needs}")
  }
}

///|
/// uvicorn flags mooncat cannot honour, each with the exact reason.
let refused : Array[(String, Bool, String)] = [
  (
    "reload", false, "a save cannot change a compiled binary; run the server with mctl serve --reload, which rebuilds and restarts it",
  ),
  ("reload-dir", true, "see --reload"),
  ("reload-include", true, "see --reload"),
  ("reload-exclude", true, "see --reload"),
  ("reload-delay", true, "see --reload"),
  ("uds", true, "the async transport binds TCP only"),
  ("fd", true, "the async transport binds TCP only"),
  ("factory", false, "there is no import by string to call a factory through"),
  ("app-dir", true, "the app is linked in, not found on a path"),
  ("interface", true, "ASGI 3.0 is the only interface"),
  ("loop", true, "moonbitlang/async is the only event loop"),
  ("http", true, "there is one HTTP/1.1 implementation; --h2c picks HTTP/2"),
  ("ws", true, "there is one WebSocket implementation"),
  ("log-config", true, "logging is configured in code, through Config::logger"),
  ("env-file", true, "read the file yourself and build a Config"),
  (
    "ssl-version", true, "versions are set on @tls.Server, and serve_tls_server takes it",
  ),
  ("ssl-cert-reqs", true, "client certificates are not requested"),
  ("ssl-ca-certs", true, "client certificates are not requested"),
  (
    "headers", true, "the headers every response starts with are Config.server_headers, which a program sets",
  ),
  ("use-colors", false, "the log carries no colour, and its layout is fixed"),
  (
    "timeout-worker-healthcheck", true, "the supervisor replaces a worker that exits; workers are not pinged",
  ),
]
