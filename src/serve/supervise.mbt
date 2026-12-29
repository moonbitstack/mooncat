// Entry point for graceful multi-worker serving.

///|
/// Serve a moonasgi application with graceful shutdown and optional multi-worker
/// supervision (`Config::workers > 1`).
pub async fn serve_graceful(
  app : @moonasgi.AsgiApp,
  config : @config.Config,
  handle~ : ShutdownHandle = ShutdownHandle::new(),
  listening? : Listening,
) -> Unit {
  run(app, config, handle, None, Both, listening?)
}
