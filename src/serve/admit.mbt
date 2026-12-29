// Admission control and overload shedding backed by `@moonward`.

///|
/// Open seam for request admission policies (bulkhead, adaptive concurrency, custom).
pub(open) trait AdmissionPolicy {
  fn try_admit(Self, Int64) -> Bool
  fn release(Self, Int64) -> Unit
  fn retry_after(Self) -> Int32
}

///|
/// Fixed concurrency bulkhead backed by `@moonward.Gate`.
pub struct GateAdmission {
  gate : @moonward.Gate
  retry_secs : Int32
}

///|
pub fn GateAdmission::new(
  limit : Int32,
  retry_secs~ : Int32 = 1,
) -> GateAdmission {
  { gate: @moonward.Gate::new(limit), retry_secs, }
}

///|
pub impl AdmissionPolicy for GateAdmission with fn try_admit(self, now) {
  self.gate.acquire(now)
}

///|
pub impl AdmissionPolicy for GateAdmission with fn release(self, now) {
  self.gate.release(now)
}

///|
pub impl AdmissionPolicy for GateAdmission with fn retry_after(self) {
  self.retry_secs
}

///|
pub extend GateAdmission with AdmissionPolicy::{try_admit, release, retry_after}

///|
/// Adaptive concurrency admission backed by `@moonward.Limiter` (Vegas/AIMD).
pub struct AdaptiveAdmission {
  limiter : @moonward.Limiter
  leases : @deque.Deque[@moonward.Lease]
  retry_secs : Int32
}

///|
pub fn AdaptiveAdmission::new(
  rule~ : @moonward.Rule = @moonward.Rule::Vegas(@moonward.vegas),
  retry_secs~ : Int32 = 1,
) -> AdaptiveAdmission {
  {
    limiter: @moonward.Limiter::new(rule~),
    leases: @deque.Deque([]),
    retry_secs,
  }
}

///|
pub fn AdaptiveAdmission::flying(self : AdaptiveAdmission) -> Int32 {
  self.limiter.flying()
}

///|
pub fn AdaptiveAdmission::limit(self : AdaptiveAdmission) -> Int32 {
  self.limiter.limit()
}

///|
pub impl AdmissionPolicy for AdaptiveAdmission with fn try_admit(self, now) {
  match self.limiter.acquire(now) {
    Some(lease) => {
      self.leases.push_back(lease)
      true
    }
    None => false
  }
}

///|
pub impl AdmissionPolicy for AdaptiveAdmission with fn release(self, now) {
  if self.leases.pop_front() is Some(lease) {
    lease.pass(now)
  }
}

///|
pub impl AdmissionPolicy for AdaptiveAdmission with fn retry_after(self) {
  self.retry_secs
}

///|
pub extend AdaptiveAdmission with AdmissionPolicy::{
  try_admit,
  release,
  retry_after,
}

///|
/// Format an HTTP/1.1 `503 Service Unavailable` response with `Retry-After`.
pub fn service_unavailable_h1(retry_after : Int32) -> String {
  "HTTP/1.1 503 Service Unavailable\r\n" +
  "content-length: 0\r\n" +
  "retry-after: \{retry_after}\r\n" +
  "connection: close\r\n\r\n"
}

///|
/// Classify an admission rejection into `@moonward.ErrorClass::Exceeded`.
pub fn admission_error_class() -> @moonward.ErrorClass {
  @moonward.ErrorClass::Exceeded
}
