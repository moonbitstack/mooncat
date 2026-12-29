// Whitebox tests moved out of server.mbt.

///|
async test "serve_config stops itself after limit_max_requests" {
  @async.with_task_group(g => {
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
    let listening = Listening::new()
    let srv = g.spawn(() => {
      serve_config(
        app,
        @config.Config::new(
          port=0,
          limit_max_requests=2,
          logger=@config.Logger::silent(),
        ),
        listening~,
      )
    })
    let base = "http://" + listening.addr().to_string()
    let (first, _b1) = @http.get(base + "/one")
    assert_eq(first.code, 200)
    let (second, _b2) = @http.get(base + "/two")
    assert_eq(second.code, 200)
    let stopped = @async.with_timeout_opt(5000, () => srv.wait())
    if stopped is None {
      srv.cancel()
    }
    assert_eq(stopped is Some(_), true)
  })
}

///|
test "helpers: query split, reason" {
  let (p, q) = split_query("/x/y?a=1&b=2")
  assert_eq(p, "/x/y")
  assert_eq(q, "a=1&b=2")
  let (p2, q2) = split_query("/noquery")
  assert_eq(p2, "/noquery")
  assert_eq(q2, "")
  assert_eq(@config.reason(404), "Not Found")
  assert_eq(@config.reason(200), "OK")
}

///|
async test "serve responds 200 with body over a real socket" {
  @async.with_task_group(g => {
    let app : @moonasgi.AsgiApp = (_scope, _receive, send) => {
      send(
        @moonasgi.Event::HttpResponseStart(
          status=200,
          headers=[("content-type", "text/plain")],
          trailers=false,
        ),
      )
      send(
        @moonasgi.Event::HttpResponseBody(
          body=b"hi from mooncat",
          more_body=false,
        ),
      )
    }
    let listening = Listening::new()
    let task = g.spawn(() => serve(app, port=0, listening~))
    let (resp, _body) = @http.get(
      "http://" + listening.addr().to_string() + "/",
    )
    assert_eq(resp.code, 200)
    task.cancel()
  })
}

///|
async test "lifespan drives startup then shutdown in order" {
  @async.with_task_group(g => {
    let log : Array[String] = []
    let app : @moonasgi.AsgiApp = (scope, receive, send) => {
      guard scope is Lifespan(_) else { return }
      for ;; {
        match receive() {
          LifespanStartup => {
            log.push("startup")
            send(@moonasgi.Event::LifespanStartupComplete)
          }
          LifespanShutdown => {
            log.push("shutdown")
            send(@moonasgi.Event::LifespanShutdownComplete)
            break
          }
          _ => ()
        }
      }
    }
    let lifespan = @lifespan.Driver::new(app)
    lifespan.spawn(g)
    lifespan.startup()
    lifespan.shutdown()
    assert_eq(log, ["startup", "shutdown"])
  })
}

///|
async fn ws_echo_app(
  scope : @moonasgi.Scope,
  receive : @moonasgi.Receive,
  send : @moonasgi.Send,
) -> Unit {
  guard scope is WebSocket(_) else { return }
  guard receive() is WebSocketConnect else { return }
  send(@moonasgi.Event::WebSocketAccept(subprotocol=None, headers=[]))
  for ;; {
    match receive() {
      WebSocketReceive(text~, bytes~) =>
        match (text, bytes) {
          (Some(t), _) => send(@moonasgi.Event::WebSocketSendText(t))
          (_, Some(b)) => send(@moonasgi.Event::WebSocketSendBytes(b))
          _ => ()
        }
      WebSocketDisconnect(..) => break
      _ => break
    }
  }
}

///|
async test "websocket bridge: full text + binary round-trip through the SEAM" {
  @async.with_task_group(g => {
    let listening = Listening::new()
    let task = g.spawn(() => serve(ws_echo_app, port=0, listening~))
    let ws = @websocket.connect(
      "ws://" + listening.addr().to_string() + "/chat",
    )
    ws.send_text("hello mooncat")
    assert_eq(ws.recv().read_all().text(), "hello mooncat")
    ws.send_text("second")
    assert_eq(ws.recv().read_all().text(), "second")
    ws.send_binary(b"\x00\x01\x02\xfe\xff"[:])
    assert_eq(ws.recv().read_all().binary(), b"\x00\x01\x02\xfe\xff")
    ws.send_close(code=Normal)
    ws.close()
    task.cancel()
  })
}

///|
async test "websocket bridge: offered subprotocols reach the scope" {
  @async.with_task_group(g => {
    let seen : Array[String] = []
    let app : @moonasgi.AsgiApp = (scope, receive, send) => {
      guard scope is WebSocket(ws_scope) else { return }
      for sp in ws_scope.subprotocols {
        seen.push(sp)
      }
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
    let task = g.spawn(() => serve(app, port=0, listening~))
    let ws = @websocket.connect(
      "ws://" + listening.addr().to_string() + "/chat",
      headers={ "sec-websocket-protocol": "chat, superchat" },
    )
    ws.send_text("go")
    assert_eq(ws.recv().read_all().text(), "go")
    assert_eq(seen, ["chat", "superchat"])
    ws.close()
    task.cancel()
  })
}

///|
async test "the request scope carries the peer, the bind address, and a decoded path" {
  @async.with_task_group(g => {
    let seen : Array[String] = []
    let app : @moonasgi.AsgiApp = (scope, _receive, send) => {
      match scope {
        Http(hs) => {
          seen.push(hs.path)
          seen.push(@utf8.decode_lossy(hs.raw_path.unwrap()))
          seen.push(hs.root_path)
          seen.push(
            match hs.client {
              Some((host, _port)) => host
              None => "no-client"
            },
          )
          seen.push(
            match hs.server {
              Some((host, Some(port))) => host + ":" + port.to_string()
              Some((host, None)) => host
              None => "no-server"
            },
          )
          send(
            @moonasgi.Event::HttpResponseStart(
              status=200,
              headers=[],
              trailers=false,
            ),
          )
          send(@moonasgi.Event::HttpResponseBody(body=b"ok", more_body=false))
        }
        _ => ()
      }
    }
    let listening = Listening::new()
    let task = g.spawn(() => {
      serve_config(
        app,
        @config.Config::new(port=0, root_path="/api"),
        listening~,
      )
    })
    let (resp, _b) = @http.get(
      "http://" + listening.addr().to_string() + "/files/a%2Fb/caf%C3%A9",
    )
    assert_eq(resp.code, 200)
    assert_eq(seen[0], "/files/a/b/café")
    assert_eq(seen[1], "/files/a%2Fb/caf%C3%A9")
    assert_eq(seen[2], "/api")
    assert_eq(seen[3], "127.0.0.1")
    assert_eq(seen[4], listening.addr().to_string())
    task.cancel()
  })
}

///|
async test "the server logs each request and turns an app failure into a 500" {
  @async.with_task_group(g => {
    let lines : Array[String] = []
    let app : @moonasgi.AsgiApp = (scope, _receive, send) => {
      match scope {
        Http(hs) => {
          if hs.path == "/boom" {
            fail("handler blew up")
          }
          send(
            @moonasgi.Event::HttpResponseStart(
              status=201,
              headers=[],
              trailers=false,
            ),
          )
          send(@moonasgi.Event::HttpResponseBody(body=b"ok", more_body=false))
        }
        _ => ()
      }
    }
    let listening = Listening::new()
    let task = g.spawn(() => {
      serve_config(
        app,
        @config.Config::new(
          port=0,
          logger=@config.Logger::new(write=line => lines.push(line)),
        ),
        listening~,
      )
    })
    let base = "http://" + listening.addr().to_string()
    let (ok, _b) = @http.get(base + "/hello")
    assert_eq(ok.code, 201)
    let (boom, _b2) = @http.get(base + "/boom")
    assert_eq(boom.code, 500)
    @async.sleep(100)
    let joined = lines.join(" | ")
    assert_eq(joined.contains("Started server process"), true)
    assert_eq(joined.contains("\"GET /hello HTTP/1.1\" 201"), true)
    assert_eq(joined.contains("exception in ASGI application"), true)
    assert_eq(joined.contains("\"GET /boom HTTP/1.1\" 500"), true)
    task.cancel()
  })
}

///|
async test "lifespan state reaches every request scope, a copy each" {
  @async.with_task_group(g => {
    let seen : Array[String] = []
    let app : @moonasgi.AsgiApp = (scope, receive, send) => {
      match scope {
        Lifespan(s) =>
          for ;; {
            match receive() {
              LifespanStartup => {
                s.state["db"] = "ready"
                send(LifespanStartupComplete)
              }
              _ => {
                send(LifespanShutdownComplete)
                break
              }
            }
          }
        Http(h) => {
          seen.push(
            h.state.get("db").map(j => @moonjson.dumps(j)).unwrap_or("none") +
            " " +
            h.state.contains("mine").to_string(),
          )
          h.state["mine"] = true
          ignore(receive())
          send(HttpResponseStart(status=200, headers=[], trailers=false))
          send(HttpResponseBody(body=b"ok", more_body=false))
        }
        _ => ()
      }
    }
    let listening = Listening::new()
    let task = g.spawn(() => {
      serve_config(
        app,
        @config.Config::new(port=0, logger=@config.Logger::silent()),
        listening~,
      )
    })
    let base = "http://" + listening.addr().to_string()
    let (first, _) = @http.get(base + "/a")
    let (second, _) = @http.get(base + "/b")
    assert_eq(first.code, 200)
    assert_eq(second.code, 200)
    assert_eq(seen, ["\"ready\" false", "\"ready\" false"])
    task.cancel()
  })
}

///|
async test "an application that only knows HTTP is served under the default lifespan mode" {
  @async.with_task_group(g => {
    let app : @moonasgi.AsgiApp = (scope, receive, send) => {
      guard scope is Http(_) else { fail("not a lifespan app") }
      ignore(receive())
      send(HttpResponseStart(status=200, headers=[], trailers=false))
      send(HttpResponseBody(body=b"ok", more_body=false))
    }
    let listening = Listening::new()
    let task = g.spawn(() => {
      serve_config(
        app,
        @config.Config::new(port=0, logger=@config.Logger::silent()),
        listening~,
      )
    })
    let (resp, _) = @http.get("http://" + listening.addr().to_string() + "/")
    assert_eq(resp.code, 200)
    task.cancel()
  })
}
