// Whitebox tests moved out of http1.mbt.

///|
async fn drain_pipe(r : @pipe.PipeRead) -> Bytes {
  let buf = Buffer()
  for ;; {
    match r.read_some() {
      Some(chunk) => buf.write_bytesview(chunk)
      None => break
    }
  }
  buf.to_bytes()
}

///|
fn bytes_has(hay : Bytes, needle : Bytes) -> Bool {
  let n = needle.length()
  if n == 0 {
    return true
  }
  let mut i = 0
  while i + n <= hay.length() {
    let mut j = 0
    while j < n && hay[i + j] == needle[j] {
      j = j + 1
    }
    if j == n {
      return true
    }
    i = i + 1
  }
  false
}

///|
async fn run_h1(
  req : @http1.Request,
  config~ : @config.Config = @config.Config::new(),
  headers~ : Array[(String, String)] = [],
) -> Bytes {
  let (req_r, req_w) = @pipe.pipe()
  req_w.close()
  let (resp_r, resp_w) = @pipe.pipe()
  let app : @moonasgi.AsgiApp = (_scope, _receive, send) => {
    send(
      @moonasgi.Event::HttpResponseStart(status=200, headers~, trailers=false),
    )
    send(@moonasgi.Event::HttpResponseBody(body=b"hi", more_body=false))
  }
  let _ = dispatch_http1(app, req, Inbox::new(req_r), resp_w, config~)
  resp_w.close()
  drain_pipe(resp_r)
}

///|
async test "http1: a HEAD request keeps content-length but suppresses the body" {
  let head_resp = run_h1(h1("HEAD", "HTTP/1.1", ""))
  assert_eq(bytes_has(head_resp, b"content-length: 2"), true)
  assert_eq(bytes_has(head_resp, b"hi"), false)
  assert_eq(bytes_has(run_h1(h1_req("HTTP/1.1")), b"hi"), true)
}

///|
async fn run_head(
  req : @http1.Request,
  declared~ : String?,
  stream~ : Bool,
) -> Bytes {
  let (req_r, req_w) = @pipe.pipe()
  req_w.close()
  let (resp_r, resp_w) = @pipe.pipe()
  let headers = match declared {
    Some(length) => [("content-type", "text/plain"), ("content-length", length)]
    None => [("content-type", "text/plain")]
  }
  let app : @moonasgi.AsgiApp = (_scope, _receive, send) => {
    send(
      @moonasgi.Event::HttpResponseStart(status=200, headers~, trailers=false),
    )
    if !stream {
      send(@moonasgi.Event::HttpResponseBody(body=b"", more_body=false))
    }
  }
  let _ = dispatch_http1(app, req, Inbox::new(req_r), resp_w)
  resp_w.close()
  drain_pipe(resp_r)
}

///|
async test "http1: a HEAD answer reports the length the app declares, not 0" {
  let whole = run_head(
    h1("HEAD", "HTTP/1.1", ""),
    declared=Some("1234"),
    stream=false,
  )
  assert_eq(bytes_has(whole, b"content-length: 1234"), true)
  assert_eq(bytes_has(whole, b"content-length: 0"), false)
  let bare = run_head(
    h1("HEAD", "HTTP/1.1", ""),
    declared=Some("1234"),
    stream=true,
  )
  assert_eq(bytes_has(bare, b"content-length: 1234"), true)
  let unsized = run_head(
    h1("HEAD", "HTTP/1.1", ""),
    declared=None,
    stream=false,
  )
  assert_eq(bytes_has(unsized, b"content-length: 0"), true)
  let get = run_head(
    h1("GET", "HTTP/1.1", ""),
    declared=Some("1234"),
    stream=false,
  )
  assert_eq(bytes_has(get, b"content-length: 0"), true)
}

///|
async test "http1: the response signals connection close and HTTP/1.0 keep-alive" {
  let close_11 = run_h1(h1("GET", "HTTP/1.1", "connection: close\r\n"))
  assert_eq(bytes_has(close_11, b"connection: close"), true)
  assert_eq(bytes_has(run_h1(h1_req("HTTP/1.0")), b"connection: close"), true)
  let ka_10 = run_h1(h1("GET", "HTTP/1.0", "connection: keep-alive\r\n"))
  assert_eq(bytes_has(ka_10, b"connection: keep-alive"), true)
  assert_eq(bytes_has(run_h1(h1_req("HTTP/1.1")), b"connection: close"), false)
}

///|
fn h1(verb : String, version : String, fields : String) -> @http1.Request {
  let wire = @utf8.encode(
    verb + " / " + version + "\r\nhost: test\r\n" + fields + "\r\n",
  )
  @http1.request(wire[:]).0 catch {
    e => abort("a test request should parse: \{e}")
  }
}

///|
fn h1_req(version : String) -> @http1.Request {
  h1("GET", version, "")
}

///|
async test "http1: an HTTP/1.0 request is answered with an HTTP/1.0 status line" {
  let (req_r, req_w) = @pipe.pipe()
  req_w.close()
  let (resp_r, resp_w) = @pipe.pipe()
  let app : @moonasgi.AsgiApp = (_scope, _receive, send) => {
    send(
      @moonasgi.Event::HttpResponseStart(status=200, headers=[], trailers=false),
    )
    send(@moonasgi.Event::HttpResponseBody(body=b"hi", more_body=false))
  }
  let keep = dispatch_http1(app, h1_req("HTTP/1.0"), Inbox::new(req_r), resp_w)
  resp_w.close()
  let resp = drain_pipe(resp_r)
  assert_eq(resp[0:8].to_owned() == b"HTTP/1.0", true)
  assert_eq(keep, false)
}

///|
async test "http1: a streamed HTTP/1.0 response is close-delimited, not chunked" {
  let (req_r, req_w) = @pipe.pipe()
  req_w.close()
  let (resp_r, resp_w) = @pipe.pipe()
  let app : @moonasgi.AsgiApp = (_scope, _receive, send) => {
    send(
      @moonasgi.Event::HttpResponseStart(status=200, headers=[], trailers=false),
    )
    send(@moonasgi.Event::HttpResponseBody(body=b"part1", more_body=true))
    send(@moonasgi.Event::HttpResponseBody(body=b"part2", more_body=false))
  }
  let keep = dispatch_http1(app, h1_req("HTTP/1.0"), Inbox::new(req_r), resp_w)
  resp_w.close()
  let resp = drain_pipe(resp_r)
  let n = resp.length()
  assert_eq(resp[n - 5:n].to_owned() == b"part2", true)
  assert_eq(keep, false)
}

///|
async test "http1: configured server headers ride the response, unless the app sets them" {
  let (req_r, req_w) = @pipe.pipe()
  req_w.close()
  let (resp_r, resp_w) = @pipe.pipe()
  let plain : @moonasgi.AsgiApp = (_scope, _receive, send) => {
    send(
      @moonasgi.Event::HttpResponseStart(status=200, headers=[], trailers=false),
    )
    send(@moonasgi.Event::HttpResponseBody(body=b"hi", more_body=false))
  }
  let _ = dispatch_http1(
    plain,
    h1_req("HTTP/1.1"),
    Inbox::new(req_r),
    resp_w,
    config=@config.Config::new(server_headers=Map([("server", "mooncat")])),
  )
  resp_w.close()
  assert_eq(bytes_has(drain_pipe(resp_r), b"server: mooncat"), true)

  let (req_r2, req_w2) = @pipe.pipe()
  req_w2.close()
  let (resp_r2, resp_w2) = @pipe.pipe()
  let overrides : @moonasgi.AsgiApp = (_scope, _receive, send) => {
    send(
      @moonasgi.Event::HttpResponseStart(
        status=200,
        headers=[("server", "myapp")],
        trailers=false,
      ),
    )
    send(@moonasgi.Event::HttpResponseBody(body=b"hi", more_body=false))
  }
  let _ = dispatch_http1(
    overrides,
    h1_req("HTTP/1.1"),
    Inbox::new(req_r2),
    resp_w2,
    config=@config.Config::new(server_headers=Map([("server", "mooncat")])),
  )
  resp_w2.close()
  let resp2 = drain_pipe(resp_r2)
  assert_eq(bytes_has(resp2, b"server: myapp"), true)
  assert_eq(bytes_has(resp2, b"server: mooncat"), false)
}

///|
async test "http1: an idle keep-alive read gives up after timeout_keep_alive" {
  @async.with_task_group(g => {
    let (r, w) = @pipe.pipe()
    let opened = @async.now()
    let head = @async.with_timeout_opt(3000, () => {
      next_head(Inbox::new(r), @config.Config::new(timeout_keep_alive=250))
    })
    let waited = @async.now() - opened
    assert_eq(head is Some(None), true)
    assert_eq(waited >= 200L, true)
    let feeder = g.spawn(() => {
      w.write(b"GET /ok HTTP/1.1\r\nhost: x\r\n\r\n") catch {
        _ => ()
      }
      w.close()
    })
    guard next_head(Inbox::new(r), @config.Config::new(timeout_keep_alive=3000))
      is Some(req) else {
      fail("a request that arrives inside the timeout should be read")
    }
    assert_eq(req.target, "/ok")
    feeder.cancel()
  })
}

///|
async test "http1: the keep-alive read applies the configured head cap" {
  @async.with_task_group(g => {
    let head = b"GET /ok HTTP/1.1\r\nhost: x\r\nx-pad:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\r\n\r\n"
    let (r, w) = @pipe.pipe()
    let feeder = g.spawn(() => {
      w.write(head) catch {
        _ => ()
      }
      w.close()
    })
    assert_eq(
      next_head(
        Inbox::new(r),
        @config.Config::new(max_head_size=64, timeout_keep_alive=3000),
      )
      is None,
      true,
    )
    feeder.cancel()
    let (r2, w2) = @pipe.pipe()
    let feeder2 = g.spawn(() => {
      w2.write(head) catch {
        _ => ()
      }
      w2.close()
    })
    guard next_head(
        Inbox::new(r2),
        @config.Config::new(timeout_keep_alive=3000),
      )
      is Some(req) else {
      fail("the default 16 KiB cap should accept a 130-byte head")
    }
    assert_eq(req.target, "/ok")
    feeder2.cancel()
  })
}

///|
async test "http1: every response carries a well-formed Date header" {
  let resp = run_h1(h1_req("HTTP/1.1"))
  assert_eq(bytes_has(resp, b"date: "), true)
  assert_eq(bytes_has(resp, @utf8.encode(@config.http_date_now())), true)
  assert_eq(bytes_has(resp, b" GMT\r\n"), true)
}

///|
async test "http1: a trusted proxy's forwarded headers reach the self-built scope" {
  let seen : Array[String] = []
  let watcher : @moonasgi.AsgiApp = (scope, _receive, send) => {
    guard scope is Http(hs) else { return }
    seen.push(hs.scheme)
    seen.push(
      match hs.client {
        Some((host, port)) => "\{host}:\{port}"
        None => "no-client"
      },
    )
    send(
      @moonasgi.Event::HttpResponseStart(status=200, headers=[], trailers=false),
    )
    send(@moonasgi.Event::HttpResponseBody(body=b"ok", more_body=false))
  }
  let req = h1(
    "GET", "HTTP/1.1", "x-forwarded-for: 203.0.113.7\r\nx-forwarded-proto: https\r\n",
  )
  let (req_r, req_w) = @pipe.pipe()
  req_w.close()
  let (_resp_r, resp_w) = @pipe.pipe()
  let _ = dispatch_http1(
    watcher,
    req,
    Inbox::new(req_r),
    resp_w,
    config=@config.Config::new(forwarded_allow_ips=["*"]),
  )
  assert_eq(seen[0], "https")
  assert_eq(seen[1], "203.0.113.7:0")

  let strict : Array[String] = []
  let (req_r2, req_w2) = @pipe.pipe()
  req_w2.close()
  let (_resp_r2, resp_w2) = @pipe.pipe()
  let _ = dispatch_http1(
    watcher,
    req,
    Inbox::new(req_r2),
    resp_w2,
    config=@config.Config::new(forwarded_allow_ips=strict),
  )
  assert_eq(seen[2], "http")
  assert_eq(seen[3], "no-client")
}

///|
async test "http1: date_header=false leaves the Date header off" {
  let resp = run_h1(
    h1_req("HTTP/1.1"),
    config=@config.Config::new(date_header=false),
  )
  assert_eq(bytes_has(resp, b"date: "), false)
  assert_eq(bytes_has(resp, b"content-length: 2"), true)
}

///|
async test "http1: an app-supplied Date is not duplicated" {
  let fixed = "Sun, 06 Nov 1994 08:49:37 GMT"
  let resp = run_h1(h1_req("HTTP/1.1"), headers=[("date", fixed)])
  assert_eq(bytes_has(resp, @utf8.encode("date: " + fixed)), true)
  assert_eq(count_bytes(resp, b"date: "), 1)
}

///|
fn count_bytes(hay : Bytes, needle : Bytes) -> Int32 {
  let n = needle.length()
  let mut found = 0
  let mut i = 0
  while i + n <= hay.length() {
    let mut j = 0
    while j < n && hay[i + j] == needle[j] {
      j = j + 1
    }
    if j == n {
      found = found + 1
      i = i + n
    } else {
      i = i + 1
    }
  }
  found
}

///|
async test "http1: the request-head cap is configurable, not fixed" {
  let head = b"GET /ok HTTP/1.1\r\nhost: x\r\nx-pad:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\r\n\r\n"
  let (r1, w1) = @pipe.pipe()
  w1.write(head)
  w1.close()
  guard Inbox::new(r1).head(@http1.limits) is Some(req) else {
    fail("the default cap should accept a 130-byte head")
  }
  assert_eq(req.target, "/ok")
  let (r2, w2) = @pipe.pipe()
  w2.write(head)
  w2.close()
  assert_eq(Inbox::new(r2).head(@http1.Limits::new(head=64)) is None, true)
}

///|
test "upgrade: h2c detection and HTTP2-Settings decoding" {
  let hdrs = Map([
    ("upgrade", "h2c"),
    ("connection", "Upgrade, HTTP2-Settings"),
    ("http2-settings", "AAMAAABkAARAAAAAAAIAAAAA"),
  ])
  assert_true(is_h2c_upgrade(hdrs))
  assert_true(decode_h2c_settings(hdrs) is Some(_))
  assert_false(is_h2c_upgrade(Map([("upgrade", "websocket")])))
}
