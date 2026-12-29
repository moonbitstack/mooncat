// HAProxy PROXY Protocol v1 (text) and v2 (binary + TLV) first-packet parser,
// delegating base wire parsing to `@moonnet/tcp`.

///|
/// Decoded PROXY Protocol header along with optional v2 TLV metadata.
pub(all) struct ProxyHeader {
  info : @tcp.ProxyInfo
  alpn : String?
  authority : String?
}

///|
/// Parse a PROXY Protocol v1 text line (`PROXY TCP4 ... \r\n`).
/// Returns the parsed header and the byte length consumed.
pub fn parse_v1(bytes : BytesView) -> (ProxyHeader, Int32)? {
  let n = bytes.length()
  let mut end = -1
  for i = 0; i + 1 < n; i = i + 1 {
    if bytes[i] == b'\r' && bytes[i + 1] == b'\n' {
      end = i
      break
    }
  }
  guard end >= 0 else { return None }
  let line = StringBuilder()
  for i = 0; i < end; i = i + 1 {
    line.write_char(bytes[i].to_int().unsafe_to_char())
  }
  match @tcp.parse_proxy_v1(line.to_string()[:]) {
    Some(info) => Some(({ info, alpn: None, authority: None, }, end + 2))
    None => None
  }
}

///|
/// Parse a PROXY Protocol v2 binary header and extract optional ALPN (0x01)
/// and Authority/SNI (0x02) TLV values.
pub fn parse_v2(bytes : BytesView) -> (ProxyHeader, Int32)? {
  match @tcp.parse_proxy_v2(bytes) {
    Some((info, used)) => {
      let mut alpn : String? = None
      let mut authority : String? = None
      let base = if bytes.length() >= 16 {
        let fam = bytes[13].to_int()
        let addr_len = match fam {
          0x11 | 0x12 => 12
          0x21 | 0x22 => 36
          _ => 0
        }
        16 + addr_len
      } else {
        used
      }
      let mut at = base
      while at + 3 <= used {
        let kind = bytes[at].to_int()
        let len = (bytes[at + 1].to_int() << 8) | bytes[at + 2].to_int()
        at += 3
        guard at + len <= used else { break }
        if kind == 0x01 {
          alpn = Some(ascii_slice(bytes, at, len))
        } else if kind == 0x02 {
          authority = Some(ascii_slice(bytes, at, len))
        }
        at += len
      }
      Some(({ info, alpn, authority, }, used))
    }
    None => None
  }
}

///|
/// Auto-detect and parse either PROXY Protocol v1 or v2.
pub fn parse_proxy(bytes : BytesView) -> (ProxyHeader, Int32)? {
  if bytes.length() >= 12 && bytes[0] == b'\x0d' && bytes[1] == b'\x0a' {
    parse_v2(bytes)
  } else if bytes.length() >= 5 && bytes[0] == b'P' && bytes[1] == b'R' {
    parse_v1(bytes)
  } else {
    None
  }
}

///|
fn ascii_slice(bytes : BytesView, start : Int32, len : Int32) -> String {
  let out = StringBuilder()
  for i = 0; i < len; i = i + 1 {
    out.write_char(bytes[start + i].to_int().unsafe_to_char())
  }
  out.to_string()
}
