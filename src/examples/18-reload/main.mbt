///|
/// Watch a directory for source changes with `reload_watch` and trigger a
/// graceful `serve_graceful` restart via `ShutdownHandle` (← uvicorn `--reload`).
///
///     moon run src/examples/18-reload --target native
#coverage.skip
async fn main {
  @async.with_task_group(g => {
    let dir = @fs.tmpdir(prefix="mooncat-reload-demo")
    let shutdown = @mooncat.ShutdownHandle::new()
    let listening = @mooncat.Listening::new()
    let hits : Ref[Int32] = Ref(0)
    let app : @moonasgi.AsgiApp = (_scope, _receive, send) => {
      send(
        @moonasgi.Event::HttpResponseStart(
          status=200,
          headers=[],
          trailers=false,
        ),
      )
      send(@moonasgi.Event::HttpResponseBody(body=b"ok", more_body=false))
    }
    let server = g.spawn(() => {
      @mooncat.serve_graceful(
        app,
        @mooncat.Config::new(host="127.0.0.1", port=0),
        handle=shutdown,
        listening~,
      )
    })
    let watcher = g.spawn(() => {
      @mooncat.reload_watch(dir, () => {
        hits.val = hits.val + 1
        shutdown.request_stop()
      })
    })
    let _ = listening.addr()
    @async.sleep(100)
    @fs.write_file("\{dir}/app.mbt", b"// change\n")
    server.wait()
    watcher.cancel()
    println("reload triggered: \{hits.val}")
  })
}
