// RFC 8470 0-RTT early-data guard and replay strike register.

///|
/// Open seam for single-use 0-RTT ticket replay protection across TCP TLS 1.3 and QUIC.
pub(open) trait StrikeRegister {
  /// Record `token` as seen. Returns `true` if fresh, `false` if replayed.
  fn check_and_record(Self, Bytes) -> Bool
}

///|
/// Bounded in-memory strike register for single-process deployments.
pub struct MemoryStrike {
  seen : Map[Bytes, Bool]
  order : @deque.Deque[Bytes]
  capacity : Int32
}

///|
pub fn MemoryStrike::new(capacity~ : Int32 = 4096) -> MemoryStrike {
  { seen: Map([]), order: @deque.Deque([]), capacity, }
}

///|
pub impl StrikeRegister for MemoryStrike with fn check_and_record(self, token) {
  if token.length() == 0 {
    return true
  }
  if self.seen.contains(token) {
    return false
  }
  if self.capacity > 0 && self.order.length() >= self.capacity {
    if self.order.pop_front() is Some(old) {
      self.seen.remove(old)
    }
  }
  self.seen[token] = true
  self.order.push_back(token)
  true
}

///|
pub extend MemoryStrike with StrikeRegister::{check_and_record}

///|
/// Decide whether an incoming 0-RTT early-data request is allowed under `policy`.
/// Returns `false` when the server must reply `425 Too Early`.
pub fn early_data_allows(
  policy : @config.EarlyData,
  verb : String,
  ticket? : Bytes,
  register? : &StrikeRegister,
) -> Bool {
  match policy {
    Off | Refuse => false
    SafeOnly =>
      if !@config.is_safe_method(verb) {
        false
      } else {
        check_replay(ticket, register)
      }
    Accept => check_replay(ticket, register)
  }
}

///|
fn check_replay(ticket : Bytes?, register : &StrikeRegister?) -> Bool {
  match (ticket, register) {
    (Some(tok), Some(reg)) => reg.check_and_record(tok)
    _ => true
  }
}
