// HTTP/1.1 protocol upgrade detection: RFC 9113 §3.2 `Upgrade: h2c` with
// `HTTP2-Settings` validation.

///|
/// Whether an HTTP/1.1 request requests an `Upgrade: h2c` switch (RFC 9113 §3.2).
pub fn is_h2c_upgrade(headers : Map[String, String]) -> Bool {
  let upgrade = match headers.get("upgrade") {
    Some(v) => v.to_lower().trim(chars=" \t").to_owned()
    None => return false
  }
  guard upgrade == "h2c" else { return false }
  let conn = match headers.get("connection") {
    Some(v) => v.to_lower()
    None => return false
  }
  conn.contains("upgrade") &&
  conn.contains("http2-settings") &&
  headers.contains("http2-settings")
}

///|
/// Decode the base64url `HTTP2-Settings` header value carried in an `Upgrade: h2c`
/// request into raw SETTINGS payload bytes.
pub fn decode_h2c_settings(headers : Map[String, String]) -> Bytes? {
  guard headers.get("http2-settings") is Some(raw) else { return None }
  let trimmed = raw.trim(chars=" \t").to_owned()
  guard trimmed.length() > 0 else { return None }
  // Convert base64url to standard base64 with padding.
  let std = StringBuilder()
  for i = 0; i < trimmed.length(); i = i + 1 {
    let ch = trimmed[i]
    if ch == '-' {
      std.write_char('+')
    } else if ch == '_' {
      std.write_char('/')
    } else {
      std.write_char(ch.unsafe_to_char())
    }
  }
  let rem = trimmed.length() % 4
  if rem == 2 {
    std.write_string("==")
  } else if rem == 3 {
    std.write_string("=")
  }
  let decoded = @base64.decode(std.to_string()[:]) catch { _ => return None }
  if decoded.length() % 6 == 0 {
    Some(decoded)
  } else {
    None
  }
}

///|
/// The `101 Switching Protocols` response head for `Upgrade: h2c`.
pub let h2c_upgrade_response : String = "HTTP/1.1 101 Switching Protocols\r\n" +
  "connection: Upgrade\r\n" +
  "upgrade: h2c\r\n\r\n"
