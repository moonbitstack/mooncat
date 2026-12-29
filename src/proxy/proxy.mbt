// Forwarded-header handling (← uvicorn's `ProxyHeadersMiddleware`), upgraded
// with `@moonip` CIDR prefix checks, right-to-left `X-Forwarded-For` stripping,
// and RFC 7239 `Forwarded` header parsing.

///|
/// Whether `host` matches any entry in `trusted` (exact IP, IPv4/IPv6 CIDR via
/// `@moonip.Prefix`, or wildcard `"*"`).
pub fn is_trusted_ip(host : String, trusted : Array[String]) -> Bool {
  let parsed : @moonip.Addr? = Some(@moonip.Addr::parse(host[:])) catch {
    _ => None
  }
  for t in trusted {
    if t == "*" {
      return true
    }
    if host == "" {
      continue
    }
    if t == host {
      return true
    }
    if t.contains("/") && parsed is Some(addr) {
      let pref : @moonip.Prefix? = Some(
        @moonip.Prefix::parse(t[:], strict=false),
      ) catch {
        _ => None
      }
      if pref is Some(prefix) && prefix.contains(addr) {
        return true
      }
    }
  }
  false
}

///|
fn is_trusted_proxy(client : (String, Int32)?, trusted : Array[String]) -> Bool {
  let host = match client {
    Some((h, _)) => h
    None => ""
  }
  for t in trusted {
    if t == "*" {
      return true
    }
  }
  if host == "" {
    return false
  }
  is_trusted_ip(host, trusted)
}

///|
fn has_cidr(trusted : Array[String]) -> Bool {
  trusted.any(t => t.contains("/"))
}

///|
fn split_hops(raw : String) -> Array[String] {
  let out : Array[String] = []
  for part in raw.split(",") {
    let trimmed = part.trim(chars=" \t").to_owned()
    if trimmed.length() > 0 {
      out.push(trimmed)
    }
  }
  out
}

///|
/// Strip trusted hops from right to left across an `X-Forwarded-For` chain
/// using `@moonip` exact/CIDR matching. Returns the rightmost untrusted hop
/// (or the leftmost hop if every hop is trusted).
pub fn strip_forwarded_for(raw : String, trusted : Array[String]) -> String? {
  let hops = split_hops(raw)
  guard hops.length() > 0 else { return None }
  let mut i = hops.length() - 1
  while i > 0 {
    if is_trusted_ip(hops[i], trusted) {
      i -= 1
    } else {
      return Some(hops[i])
    }
  }
  Some(hops[0])
}

///|
fn first_forwarded(raw : String) -> String {
  let head = match raw.find(",") {
    Some(comma) => raw[0:comma].to_owned()
    None => raw
  }
  head.trim(chars=" \t").to_owned()
}

///|
/// Parse the first element of an RFC 7239 `Forwarded` header, extracting `for`
/// and `proto` parameters.
pub fn parse_forwarded(raw : String) -> (String?, String?) {
  let first = first_forwarded(raw)
  let mut client : String? = None
  let mut proto : String? = None
  for part in first.split(";") {
    let kv = part.trim(chars=" \t").to_owned()
    match kv.find("=") {
      Some(eq) => {
        let k = kv[0:eq].trim(chars=" \t").to_lower()
        let v = kv[eq + 1:].trim(chars=" \t\"").to_owned()
        if k == "for" && v.length() > 0 {
          client = Some(strip_ip_port(v))
        } else if k == "proto" && v.length() > 0 {
          proto = Some(v.to_lower())
        }
      }
      None => ()
    }
  }
  (client, proto)
}

///|
fn strip_ip_port(raw : String) -> String {
  if raw.has_prefix("[") {
    match raw.find("]") {
      Some(end) => raw[1:end].to_owned()
      None => raw
    }
  } else {
    match raw.find(":") {
      Some(colon) => raw[0:colon].to_owned()
      None => raw
    }
  }
}

///|
fn map_scheme(raw : String, websocket : Bool) -> String {
  let p = raw.trim(chars=" \t").to_lower()
  if websocket {
    if p == "https" || p == "wss" {
      "wss"
    } else {
      "ws"
    }
  } else {
    p.to_owned()
  }
}

///|
/// Rewrite a request's `client` and `scheme` from a trusted proxy's forwarding
/// headers (`Forwarded` RFC 7239 or `X-Forwarded-For` / `X-Forwarded-Proto`).
/// When `trusted` contains a CIDR prefix, `X-Forwarded-For` is stripped right-to-left.
pub fn proxy_rewrite(
  headers : Map[String, String],
  client : (String, Int32)?,
  scheme : String,
  trusted~ : Array[String],
  websocket~ : Bool = false,
) -> ((String, Int32)?, String) {
  guard is_trusted_proxy(client, trusted) else { return (client, scheme) }
  let (fwd_client, fwd_proto) = match headers.get("forwarded") {
    Some(raw) => parse_forwarded(raw)
    None => (None, None)
  }
  let rewritten = match fwd_client {
    Some(ip) => Some((ip, 0))
    None =>
      match headers.get("x-forwarded-for") {
        Some(raw) => {
          let chosen = if has_cidr(trusted) {
            strip_forwarded_for(raw, trusted).unwrap_or("")
          } else {
            first_forwarded(raw)
          }
          if chosen.length() > 0 {
            Some((chosen, 0))
          } else {
            client
          }
        }
        None => client
      }
  }
  let proto = match fwd_proto {
    Some(p) => map_scheme(p, websocket)
    None =>
      match headers.get("x-forwarded-proto") {
        Some(raw) => map_scheme(raw, websocket)
        None => scheme
      }
  }
  (rewritten, proto)
}
