///|
/// Worker control plane coordinating shared-memory control payloads (`ShmArena`),
/// graceful in-flight request draining (`Drain`), hierarchical cancellation (`CancelToken`),
/// and config/reload generation broadcasts (`Watch[Int64]`).
pub struct WorkerControlPlane {
  arena : @shm.ShmArena
  drain : @lock.Drain
  cancel : @moonsync.CancelToken
  reload_gen : @chan.Watch[Int64]
  mut gen : Int64
}

///|
/// Create a `WorkerControlPlane` with `slot_count` shared-memory slots of `slot_bytes` each.
pub fn WorkerControlPlane::new(
  slot_count~ : Int32 = 16,
  slot_bytes~ : Int32 = 4096,
  backing_name? : String,
) -> WorkerControlPlane raise @moonsync.SyncError {
  {
    arena: @shm.ShmArena::new(slot_count~, slot_bytes~, backing_name?),
    drain: @lock.Drain::new(),
    cancel: @moonsync.CancelToken::new(),
    reload_gen: @chan.Watch::new(0L),
    gen: 0L,
  }
}

///|
/// Admit an in-flight request if the control plane is not cancelled or draining.
pub fn WorkerControlPlane::admit(self : WorkerControlPlane) -> Bool {
  if self.cancel.is_cancelled() {
    return false
  }
  self.drain.enter()
}

///|
/// Mark a previously admitted request as finished.
pub fn WorkerControlPlane::leave(self : WorkerControlPlane) -> Unit {
  self.drain.leave()
}

///|
/// Cancel all child tokens and close the drain gate to new requests.
pub fn WorkerControlPlane::begin_shutdown(self : WorkerControlPlane) -> Unit {
  self.cancel.cancel()
  self.drain.close()
}

///|
/// Return whether shutdown has been requested and all admitted requests have left.
pub fn WorkerControlPlane::is_drained(self : WorkerControlPlane) -> Bool {
  self.drain.is_drained()
}

///|
/// Derive a child `CancelToken` linked to this control plane's shutdown.
pub fn WorkerControlPlane::child_token(
  self : WorkerControlPlane,
) -> @moonsync.CancelToken {
  self.cancel.child()
}

///|
/// Advance the reload generation counter and notify all `WatchRx` subscribers.
pub fn WorkerControlPlane::bump_reload(self : WorkerControlPlane) -> Int64 {
  self.gen += 1L
  self.reload_gen.send(self.gen)
  self.gen
}

///|
/// Subscribe to reload generation updates.
pub fn WorkerControlPlane::subscribe_reload(
  self : WorkerControlPlane,
) -> @chan.WatchRx[Int64] {
  self.reload_gen.subscribe()
}

///|
/// Loan a shared-memory slot for `owner_pid` without publishing it yet.
pub fn WorkerControlPlane::loan_control(
  self : WorkerControlPlane,
  owner_pid~ : Int32 = @shm.current_pid(),
) -> @shm.ShmLoan raise @moonsync.SyncError {
  self.arena.loan(owner_pid~)
}

///|
/// Loan a shared-memory slot for `owner_pid`, write `payload`, and publish a `ShmSample`.
pub fn WorkerControlPlane::publish_control(
  self : WorkerControlPlane,
  payload : BytesView,
  owner_pid~ : Int32 = @shm.current_pid(),
) -> @shm.ShmSample raise @moonsync.SyncError {
  let loan = self.arena.loan(owner_pid~)
  loan.write_bytes(payload)
  self.arena.publish(loan)
}

///|
/// Reclaim slots owned by dead worker PIDs according to `is_alive`.
pub fn WorkerControlPlane::reclaim_dead_workers(
  self : WorkerControlPlane,
  is_alive~ : (Int32) -> Bool = @shm.is_pid_alive,
) -> Int32 {
  self.arena.reclaim_dead_owners(is_alive~)
}

///|
/// Return the number of currently free shared-memory slots.
pub fn WorkerControlPlane::free_slots(self : WorkerControlPlane) -> Int32 {
  self.arena.free_slots()
}

///|
/// Broadcast a rotated TLS session ticket key over `ShmArena` and bump the reload generation.
pub fn WorkerControlPlane::rotate_ticket_key(
  self : WorkerControlPlane,
  key : BytesView,
  owner_pid~ : Int32 = @shm.current_pid(),
) -> (@shm.ShmSample, Int64) raise @moonsync.SyncError {
  let sample = self.publish_control(key, owner_pid~)
  let gen = self.bump_reload()
  (sample, gen)
}

///|
pub impl @moonsync.Closable for WorkerControlPlane with fn close_sync(self) {
  self.begin_shutdown()
  self.arena.close()
}
