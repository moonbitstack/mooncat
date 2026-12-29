// Per-connection dispatch loop and shared serving runner.

///|
/// Fill `{port}` in a header value with the bound socket port.
fn substitute_port(template : String, port : Int32) -> String {
  let out = StringBuilder()
  let mut first = true
  for part in template.split("{port}") {
    if !first {
      out.write_string(port.to_string())
    }
    first = false
    out.write_string(part.to_owned())
  }
  out.to_string()
}

///|
/// What a listener speaks: HTTP/1.1 + HTTP/2 sniffing, or prior-knowledge h2c.
priv enum Speak {
  Both
  H2
}

///|
/// Serve one accepted HTTP/1.1 connection (with keep-alive and upgrade support).
async fn serve_conn(
  app : @moonasgi.AsgiApp,
  reader : &@io.Reader,
  writer : &@io.Writer,
  link : Link,
  config : @config.Config,
  load : Load,
) -> Unit {
  let inbox = Inbox::new(reader)
  for ;; {
    guard next_head(inbox, config) is Some(req) else {
      if inbox.refused is Some(e) {
        config.logger.log(@moonlog.warn, "Invalid HTTP request received.")
        writer.write(refusal(e.status()))
      }
      break
    }
    if !load.enter(config.limit_concurrency) {
      config.logger.log(
        @moonlog.warn, "Exceeded concurrency limit, refusing with 503",
      )
      writer.write(service_unavailable_h1(1))
      break
    }
    let keep = {
      defer load.leave_req()
      dispatch_http1(app, req, inbox, writer, link~, config~)
    }
    if load.count(config) {
      break
    }
    guard keep else { break }
  }
}

///|
/// Shared serving loop for every entry point (`serve*`).
async fn run(
  app : @moonasgi.AsgiApp,
  config : @config.Config,
  handle : ShutdownHandle,
  tls : @tls.Server?,
  speak : Speak,
  beside? : async (Site) -> Unit,
  alt_svc~ : String = "",
  listening? : Listening,
) -> Unit {
  if config.workers > 1 && !is_worker() {
    return supervise(config)
  }
  let listening = listening.unwrap_or(Listening::new())
  serve_here(app, config, handle, tls, speak, listening, beside?, alt_svc~) catch {
    e if is_worker() && !listening.bound() => leave_failed(config, e)
    e => raise e
  }
}

///|
/// This process's share of the serving loop.
async fn serve_here(
  app : @moonasgi.AsgiApp,
  config : @config.Config,
  handle : ShutdownHandle,
  tls : @tls.Server?,
  speak : Speak,
  listening : Listening,
  beside? : async (Site) -> Unit,
  alt_svc~ : String = "",
) -> Unit {
  @async.with_task_group(g => {
    let lifespan = @lifespan.Driver::new(
      app,
      mode=config.lifespan,
      logger=config.logger,
    )
    lifespan.spawn(g)
    lifespan.startup()
    let bound = @socket.Addr::parse(config.bind())
    let server = @socket.TcpServer(
      bound,
      dual_stack=config.dual_stack,
      reuse_addr=config.reuse_addr,
      reuse_port_lb=config.workers > 1,
    )
    let bound = server.addr
    listening.set(bound)
    let config = if alt_svc.length() > 0 {
      let headers = config.server_headers.copy()
      headers["alt-svc"] = substitute_port(alt_svc, bound.port())
      { ..config, port: bound.port(), server_headers: headers, }
    } else if config.port == 0 {
      { ..config, port: bound.port(), }
    } else {
      config
    }
    let scheme = if tls is Some(_) { "https" } else { "http" }
    config.logger.log(
      @moonlog.info,
      "Started server process on \{scheme}://" + config.bind(),
    )
    let load = Load::new(handle, limit?=config.limit_concurrency)
    let acceptor = g.spawn(
      () => {
        accept_loop(
          g,
          server,
          app,
          load,
          config,
          bound,
          tls,
          speak,
          lifespan.state,
        )
      },
      allow_failure=true,
    )
    let site : Site = { config, bound, load, state: lifespan.state, }
    let neighbour = beside.map(run => {
      g.spawn(() => run(site), allow_failure=true)
    })
    handle.request.get() catch {
      _ => ()
    }
    @async.protect_from_cancel(() => {
      stop_accepting(server, load)
      acceptor.cancel()
      drain(load, config.graceful_timeout)
      if neighbour is Some(task) {
        task.cancel()
      }
      lifespan.shutdown() catch {
        _ => ()
      }
      server.close()
      handle.done.put(())
    })
  })
}
