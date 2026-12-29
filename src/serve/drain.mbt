// Graceful shutdown handle, connection/request load accounting, and drain loop.

///|
/// A handle for driving a graceful shutdown of `serve_graceful` from outside the
/// serving task (← uvicorn's `Server.should_exit` / `handle_exit`).
pub struct ShutdownHandle {
  request : @aqueue.Queue[Unit]
  done : @aqueue.Queue[Unit]
}

///|
/// Create an idle shutdown handle with empty unbounded signal queues.
pub fn ShutdownHandle::new() -> ShutdownHandle {
  {
    request: @aqueue.Queue::Queue(kind=Unbounded),
    done: @aqueue.Queue::Queue(kind=Unbounded),
  }
}

///|
/// Request a graceful shutdown and block until the server has drained in-flight
/// requests, run lifespan shutdown, and closed the listener.
pub async fn ShutdownHandle::shutdown(self : ShutdownHandle) -> Unit {
  self.request.put(())
  self.done.get()
}

///|
/// Request a graceful shutdown without waiting for it to finish.
pub async fn ShutdownHandle::request_stop(self : ShutdownHandle) -> Unit {
  self.request.put(())
}

///|
/// Cross-connection counters and optional `@moonward` admission gate.
priv struct Load {
  mut connections : Int32
  mut requests : Int32
  mut served : Int32
  handle : ShutdownHandle
  mut stopping : Bool
  gate : @moonward.Gate?
}

///|
fn Load::new(handle : ShutdownHandle, limit? : Int32) -> Load {
  {
    connections: 0,
    requests: 0,
    served: 0,
    handle,
    stopping: false,
    gate: limit.map(n => @moonward.Gate::new(n)),
  }
}

///|
/// Whether a further request would pass the concurrency ceiling (`--limit-concurrency`).
fn Load::busy(self : Load, limit : Int32?) -> Bool {
  match limit {
    Some(n) => self.connections > n || self.requests >= n
    None => false
  }
}

///|
/// Try acquiring a request slot backed by `@moonward.Gate` when configured.
fn Load::enter(self : Load, limit : Int32?) -> Bool {
  if self.busy(limit) {
    return false
  }
  match self.gate {
    Some(g) => if !g.enter() { return false }
    None => ()
  }
  self.requests += 1
  true
}

///|
/// Release a previously entered request slot.
fn Load::leave_req(self : Load) -> Unit {
  self.requests -= 1
  if self.gate is Some(g) {
    g.leave()
  }
}

///|
/// Count one answered request, and stop the server once it reaches `limit_max_requests`.
async fn Load::count(self : Load, config : @config.Config) -> Bool {
  self.served += 1
  guard over_request_limit(self.served, config.limit_max_requests) else {
    return false
  }
  config.logger.log(
    @moonlog.info, "Maximum request limit reached, stopping the server",
  )
  self.handle.request_stop()
  true
}

///|
/// Wait for in-flight connections to reach zero, bounded by `timeout` ms.
async fn drain(load : Load, timeout : Int32?) -> Unit {
  let mut waited = 0
  for ;; {
    if load.connections <= 0 {
      break
    }
    match timeout {
      Some(t) => if waited >= t { break }
      None => ()
    }
    @async.sleep(10)
    waited = waited + 10
  }
}
