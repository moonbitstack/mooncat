///|
test "mooncat formal laws" {
  assert_eq(@laws.clamp_keepalive_secs(0), 1)
  assert_eq(@laws.clamp_keepalive_secs(9999), 3600)
  assert_eq(@laws.clamp_keepalive_secs(75), 75)
  assert_true(@laws.is_server_error(503))
  assert_false(@laws.is_server_error(200))
  assert_eq(@laws.remaining_content_bytes(1024, 512), 512)
  assert_eq(@laws.remaining_content_bytes(1024, 2048), 0)
  assert_true(@laws.server_error_is_valid_status(503))
}
