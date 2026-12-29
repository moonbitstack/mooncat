///|
test "proxy: PROXY Protocol v1 parsing" {
  let wire = b"PROXY TCP4 198.51.100.1 203.0.113.2 12345 443\r\nGET / HTTP/1.1"
  match parse_proxy(wire[:]) {
    Some((hdr, used)) => {
      assert_eq(hdr.info.src, "198.51.100.1")
      assert_eq(hdr.info.src_port, 12345)
      assert_eq(hdr.info.dst_port, 443)
      assert_true(used > 0)
    }
    None => fail("expected PROXY v1 header")
  }
}
