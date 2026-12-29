///|
pub fn clamp_keepalive_secs(
  secs : Int32,
) -> Int32 where {
  proof_ensure: r => valid_keepalive_window(r),
} {
  if secs < 1 {
    1
  } else if secs > 3600 {
    3600
  } else {
    secs
  }
}

///|
#proof_pure
pub fn is_server_error(status : Int32) -> Bool {
  status >= 500 && status <= 599
}

///|
pub fn remaining_content_bytes(
  total : Int32,
  sent : Int32,
) -> Int32 where {
  proof_require: total >= 0 && sent >= 0,
  proof_ensure: r => r >= 0 && r <= total,
} {
  if sent >= total {
    0
  } else {
    total - sent
  }
}

///|
pub fn server_error_is_valid_status(
  status : Int32,
) -> Bool where {
  proof_require: status >= 500 && status <= 599,
  proof_ensure: r => r,
} {
  status >= 100 && status <= 599
}

///|
/// Z3 theorem: flow-control window credit return never exceeds `2^31 - 1`
/// and never drops below zero.
pub fn law_flow_window_conservation(
  window : Int32,
  consumed : Int32,
  max_window : Int32,
) -> Int32 where {
  proof_require: window >= 0 &&
  consumed >= 0 &&
  max_window >= 0 &&
  window <= max_window,
  proof_ensure: r => r >= 0 && r <= max_window,
} {
  let room = max_window - window
  if consumed >= room {
    max_window
  } else {
    window + consumed
  }
}

///|
/// Z3 theorem: under `Refuse` (1) or `SafeOnly` (2) policy, a non-safe 0-RTT
/// request (`is_safe == false`) is never admitted.
pub fn law_early_data_safe_gate(
  policy : Int32,
  is_safe : Bool,
) -> Bool where {
  proof_require: policy >= 0 && policy <= 3,
  proof_ensure: r => !(r && (policy == 1 || (policy == 2 && !is_safe))),
} {
  if policy == 0 {
    true
  } else if policy == 1 {
    false
  } else if policy == 2 {
    is_safe
  } else {
    false
  }
}

///|
/// Z3 theorem: QUIC CID first-byte worker routing always lands in `[0, workers)`.
pub fn law_quic_cid_worker_routing(
  tag : Int32,
  workers : Int32,
) -> Int32 where {
  proof_require: tag >= 0 && workers >= 1,
  proof_ensure: r => r >= 0 && r < workers,
} {
  tag % workers
}

///|
/// Z3 theorem: two-phase GOAWAY last-stream-id is monotonically non-increasing.
pub fn law_goaway_stream_monotonic(
  prev_last : Int32,
  candidate : Int32,
) -> Int32 where {
  proof_require: prev_last >= 0 && candidate >= 0,
  proof_ensure: r => r >= 0 && r <= prev_last,
} {
  if candidate <= prev_last {
    candidate
  } else {
    prev_last
  }
}

///|
/// Z3 theorem: admission concurrency stays strictly within `[0, limit]`.
pub fn law_admission_bounded(
  active : Int32,
  limit : Int32,
) -> Bool where {
  proof_require: active >= 0 && limit >= 0,
  proof_ensure: r => !r || active < limit,
} {
  active < limit
}
