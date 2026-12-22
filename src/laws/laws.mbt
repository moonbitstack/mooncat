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
