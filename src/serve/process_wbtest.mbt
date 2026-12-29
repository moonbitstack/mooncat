// Whitebox tests moved out of process.mbt.

///|
async test "allow_failure decides whether a handler failure escapes" {
  let escaped = Ref(false)
  contain(true, () => fail("connection blew up")) catch {
    _ => escaped.val = true
  }
  assert_eq(escaped.val, false)
  contain(false, () => fail("connection blew up")) catch {
    _ => escaped.val = true
  }
  assert_eq(escaped.val, true)
}

///|
async test "graceful shutdown drains in-flight, runs lifespan shutdown, then closes the listener" {
  @async.with_task_group(g => {
    let log : Array[String] = []
    let handle = ShutdownHandle::new()
    let in_flight = Ref(false)
    let arrived = @cond_var.Cond()
    let app : @moonasgi.AsgiApp = (scope, receive, send) => {
      match scope {
        Lifespan(_) =>
          for ;; {
            match receive() {
              LifespanStartup => send(@moonasgi.Event::LifespanStartupComplete)
              LifespanShutdown => {
                log.push("lifespan-shutdown")
                send(@moonasgi.Event::LifespanShutdownComplete)
                break
              }
              _ => ()
            }
          }
        Http(_) => {
          in_flight.val = true
          arrived.broadcast()
          @async.sleep(300)
          send(
            @moonasgi.Event::HttpResponseStart(
              status=200,
              headers=[],
              trailers=false,
            ),
          )
          send(
            @moonasgi.Event::HttpResponseBody(body=b"drained", more_body=false),
          )
          log.push("request-done")
        }
        _ => ()
      }
    }
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(app, @config.Config::new(port=0), handle~, listening~)
    })
    let addr = listening.addr()
    let client = g.spawn(() => {
      let (resp, _b) = @http.get("http://" + addr.to_string() + "/")
      resp.code
    })
    while !in_flight.val {
      arrived.wait()
    }
    handle.shutdown()
    assert_eq(client.wait(), 200)
    assert_eq(log, ["request-done", "lifespan-shutdown"])
    let refused = try {
      @http.get("http://" + listening.addr().to_string() + "/") |> ignore
      false
    } catch {
      _ => true
    }
    assert_eq(refused, true)
    srv.wait()
  })
}

///|
async test "concurrent request burst is served by per-connection handlers" {
  @async.with_task_group(g => {
    let handle = ShutdownHandle::new()
    let app : @moonasgi.AsgiApp = (scope, _receive, send) => {
      guard scope is Http(_) else { return }
      @async.sleep(80)
      send(
        @moonasgi.Event::HttpResponseStart(
          status=200,
          headers=[],
          trailers=false,
        ),
      )
      send(@moonasgi.Event::HttpResponseBody(body=b"ok", more_body=false))
    }
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(app, @config.Config::new(port=0), handle~, listening~)
    })
    @async.sleep(250)
    let codes : Array[Int32] = []
    let tasks : Array[@async.Task[Unit]] = []
    for _i in 0..<8 {
      tasks.push(
        g.spawn(() => {
          let (resp, _b) = @http.get(
            "http://" + listening.addr().to_string() + "/",
          )
          codes.push(resp.code)
        }),
      )
    }
    for t in tasks {
      t.wait()
    }
    assert_eq(codes.length(), 8)
    for c in codes {
      assert_eq(c, 200)
    }
    handle.shutdown()
    srv.wait()
  })
}

///|
async fn ok_app(
  scope : @moonasgi.Scope,
  _receive : @moonasgi.Receive,
  send : @moonasgi.Send,
) -> Unit {
  guard scope is Http(_) else { return }
  send(
    @moonasgi.Event::HttpResponseStart(status=200, headers=[], trailers=false),
  )
  send(@moonasgi.Event::HttpResponseBody(body=b"ok", more_body=false))
}

///|
async test "an idle keep-alive connection is dropped after timeout_keep_alive" {
  @async.with_task_group(g => {
    let handle = ShutdownHandle::new()
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(
        ok_app,
        @config.Config::new(
          port=0,
          timeout_keep_alive=300,
          logger=@config.Logger::silent(),
        ),
        handle~,
        listening~,
      )
    })
    @async.sleep(250)
    let sock = @socket.Tcp::connect(listening.addr())
    let opened = @async.now()
    let dropped = @async.with_timeout_opt(3000, () => sock.read_some() is None)
    let waited = @async.now() - opened
    sock.close()
    assert_eq(dropped, Some(true))
    assert_eq(waited >= 200L, true)
    handle.shutdown()
    srv.wait()
  })
}

///|
async test "the request-count limit stops the server on its own" {
  @async.with_task_group(g => {
    let handle = ShutdownHandle::new()
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(
        ok_app,
        @config.Config::new(
          port=0,
          limit_max_requests=2,
          logger=@config.Logger::silent(),
        ),
        handle~,
        listening~,
      )
    })
    @async.sleep(250)
    let (first, _b1) = @http.get(
      "http://" + listening.addr().to_string() + "/one",
    )
    assert_eq(first.code, 200)
    let (second, _b2) = @http.get(
      "http://" + listening.addr().to_string() + "/two",
    )
    assert_eq(second.code, 200)
    let stopped = @async.with_timeout_opt(5000, () => srv.wait())
    if stopped is None {
      handle.request_stop()
      srv.wait()
    }
    assert_eq(stopped is Some(_), true)
    let refused = try {
      @http.get("http://" + listening.addr().to_string() + "/three") |> ignore
      false
    } catch {
      _ => true
    }
    assert_eq(refused, true)
  })
}

///|
async test "limit_concurrency refuses the overflow request with 503" {
  @async.with_task_group(g => {
    let handle = ShutdownHandle::new()
    let slow : @moonasgi.AsgiApp = (scope, _receive, send) => {
      guard scope is Http(_) else { return }
      @async.sleep(400)
      send(
        @moonasgi.Event::HttpResponseStart(
          status=200,
          headers=[],
          trailers=false,
        ),
      )
      send(@moonasgi.Event::HttpResponseBody(body=b"ok", more_body=false))
    }
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(
        slow,
        @config.Config::new(
          port=0,
          limit_concurrency=1,
          logger=@config.Logger::silent(),
        ),
        handle~,
        listening~,
      )
    })
    @async.sleep(250)
    let codes : Array[Int32] = []
    let first = g.spawn(() => {
      let (resp, _b) = @http.get(
        "http://" + listening.addr().to_string() + "/slow",
      )
      codes.push(resp.code)
    })
    @async.sleep(120)
    let (overflow, _b) = @http.get(
      "http://" + listening.addr().to_string() + "/overflow",
    )
    assert_eq(overflow.code, 503)
    first.wait()
    assert_eq(codes, [200])
    handle.shutdown()
    srv.wait()
  })
}

///|
async test "graceful serve honours max_connections" {
  @async.with_task_group(g => {
    let handle = ShutdownHandle::new()
    let live = Ref(0)
    let peak = Ref(0)
    let counted : @moonasgi.AsgiApp = (scope, _receive, send) => {
      guard scope is Http(_) else { return }
      live.val = live.val + 1
      if live.val > peak.val {
        peak.val = live.val
      }
      @async.sleep(120)
      live.val = live.val - 1
      send(
        @moonasgi.Event::HttpResponseStart(
          status=200,
          headers=[],
          trailers=false,
        ),
      )
      send(@moonasgi.Event::HttpResponseBody(body=b"ok", more_body=false))
    }
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(
        counted,
        @config.Config::new(
          port=0,
          max_connections=1,
          timeout_keep_alive=200,
          logger=@config.Logger::silent(),
        ),
        handle~,
        listening~,
      )
    })
    @async.sleep(250)
    let tasks : Array[@async.Task[Unit]] = []
    let codes : Array[Int32] = []
    for _i in 0..<4 {
      tasks.push(
        g.spawn(() => {
          let (resp, _b) = @http.get(
            "http://" + listening.addr().to_string() + "/",
          )
          codes.push(resp.code)
        }),
      )
    }
    for t in tasks {
      t.wait()
    }
    assert_eq(codes.length(), 4)
    assert_eq(peak.val, 1)
    handle.shutdown()
    srv.wait()
  })
}

///|
async test "a trusted proxy's forwarded headers reach the scope" {
  @async.with_task_group(g => {
    let handle = ShutdownHandle::new()
    let seen : Array[String] = []
    let app : @moonasgi.AsgiApp = (scope, _receive, send) => {
      guard scope is Http(hs) else { return }
      seen.push(
        match hs.client {
          Some((host, port)) => "\{host}:\{port}"
          None => "no-client"
        },
      )
      seen.push(hs.scheme)
      send(
        @moonasgi.Event::HttpResponseStart(
          status=200,
          headers=[],
          trailers=false,
        ),
      )
      send(@moonasgi.Event::HttpResponseBody(body=b"ok", more_body=false))
    }
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(
        app,
        @config.Config::new(port=0, logger=@config.Logger::silent()),
        handle~,
        listening~,
      )
    })
    @async.sleep(250)
    let (resp, _b) = @http.get("http://" + listening.addr().to_string() + "/", headers={
      "x-forwarded-for": "203.0.113.7, 10.0.0.9",
      "x-forwarded-proto": "https",
    })
    assert_eq(resp.code, 200)
    assert_eq(seen[0], "203.0.113.7:0")
    assert_eq(seen[1], "https")
    handle.shutdown()
    srv.wait()
  })
}

///|
async test "an untrusted peer's forwarded headers are ignored" {
  @async.with_task_group(g => {
    let handle = ShutdownHandle::new()
    let seen : Array[String] = []
    let app : @moonasgi.AsgiApp = (scope, _receive, send) => {
      guard scope is Http(hs) else { return }
      seen.push(
        match hs.client {
          Some((host, _port)) => host
          None => "no-client"
        },
      )
      seen.push(hs.scheme)
      send(
        @moonasgi.Event::HttpResponseStart(
          status=200,
          headers=[],
          trailers=false,
        ),
      )
      send(@moonasgi.Event::HttpResponseBody(body=b"ok", more_body=false))
    }
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(
        app,
        @config.Config::new(
          port=0,
          forwarded_allow_ips=["10.0.0.1"],
          logger=@config.Logger::silent(),
        ),
        handle~,
        listening~,
      )
    })
    @async.sleep(250)
    let (resp, _b) = @http.get("http://" + listening.addr().to_string() + "/", headers={
      "x-forwarded-for": "203.0.113.7",
      "x-forwarded-proto": "https",
    })
    assert_eq(resp.code, 200)
    assert_eq(seen[0], "127.0.0.1")
    assert_eq(seen[1], "http")
    handle.shutdown()
    srv.wait()
  })
}

///|
async test "a trusted proxy's forwarded headers reach a websocket scope" {
  @async.with_task_group(g => {
    let handle = ShutdownHandle::new()
    let seen : Array[String] = []
    let app : @moonasgi.AsgiApp = (scope, receive, send) => {
      guard scope is WebSocket(ws) else { return }
      seen.push(ws.scheme)
      seen.push(
        match ws.client {
          Some((host, port)) => "\{host}:\{port}"
          None => "no-client"
        },
      )
      guard receive() is WebSocketConnect else { return }
      send(@moonasgi.Event::WebSocketAccept(subprotocol=None, headers=[]))
      match receive() {
        WebSocketReceive(text~, bytes=_) =>
          match text {
            Some(t) => send(@moonasgi.Event::WebSocketSendText(t))
            None => ()
          }
        _ => ()
      }
    }
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(
        app,
        @config.Config::new(port=0, logger=@config.Logger::silent()),
        handle~,
        listening~,
      )
    })
    @async.sleep(250)
    let ws = @websocket.connect(
      "ws://" + listening.addr().to_string() + "/chat",
      headers={ "x-forwarded-for": "203.0.113.7", "x-forwarded-proto": "https" },
    )
    ws.send_text("go")
    assert_eq(ws.recv().read_all().text(), "go")
    ws.close()
    assert_eq(seen[0], "wss")
    assert_eq(seen[1], "203.0.113.7:0")
    handle.shutdown()
    srv.wait()
  })
}

///|
async test "a served response carries a Date header" {
  @async.with_task_group(g => {
    let handle = ShutdownHandle::new()
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(
        ok_app,
        @config.Config::new(port=0, logger=@config.Logger::silent()),
        handle~,
        listening~,
      )
    })
    @async.sleep(250)
    let (resp, _b) = @http.get("http://" + listening.addr().to_string() + "/")
    assert_eq(resp.code, 200)
    guard resp.headers.get("date") is Some(stamped) else {
      fail("the response carried no Date header")
    }
    assert_eq(stamped.length(), 29)
    assert_eq(stamped[25:].to_owned(), " GMT")
    handle.shutdown()
    srv.wait()
  })
}

///|
async test "graceful serve bridges a websocket round-trip" {
  @async.with_task_group(g => {
    let handle = ShutdownHandle::new()
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_graceful(
        ws_echo_app,
        @config.Config::new(port=0),
        handle~,
        listening~,
      )
    })
    @async.sleep(250)
    let ws = @websocket.connect(
      "ws://" + listening.addr().to_string() + "/chat",
    )
    ws.send_text("via graceful")
    assert_eq(ws.recv().read_all().text(), "via graceful")
    ws.send_binary(b"\x01\x02\x03\xff"[:])
    assert_eq(ws.recv().read_all().binary(), b"\x01\x02\x03\xff")
    ws.send_close(code=Normal)
    ws.close()
    handle.shutdown()
    srv.wait()
  })
}

///|
test "early_data_allows enforces Refuse, SafeOnly, and StrikeRegister replay" {
  let reg = MemoryStrike::new(capacity=4)
  assert_false(early_data_allows(Refuse, "GET", ticket=b"t1", register=reg))
  assert_true(early_data_allows(SafeOnly, "GET", ticket=b"t1", register=reg))
  assert_false(early_data_allows(SafeOnly, "POST", ticket=b"t2", register=reg))
  // Replay of t1 must be rejected
  assert_false(early_data_allows(SafeOnly, "GET", ticket=b"t1", register=reg))
  assert_true(early_data_allows(Accept, "POST", ticket=b"t3", register=reg))
}

///|
test "GateAdmission and AdaptiveAdmission enforce limits" {
  let gate = GateAdmission::new(1)
  assert_true(gate.try_admit(0L))
  assert_false(gate.try_admit(0L))
  gate.release(0L)
  assert_true(gate.try_admit(0L))
  assert_eq(gate.retry_after(), 1)
  assert_eq(admission_error_class(), @moonward.ErrorClass::Exceeded)
}
