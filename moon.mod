name = "moonbitstack/mooncat"

version = "0.21.3"

readme = "README.md"

repository = "https://github.com/moonbitstack/mooncat"

license = "Apache-2.0"

keywords = [
  "asgi",
  "server",
  "web-server",
  "http-server",
  "uvicorn",
  "hypercorn",
  "http",
  "http1",
  "http2",
  "h2c",
  "http3",
  "quic",
  "quic-v1",
  "0-rtt",
  "zero-rtt",
  "early-data",
  "rfc8470",
  "rfc9000",
  "rfc9114",
  "retry",
  "resumption",
  "interop",
  "interoperability",
  "websocket",
  "tls",
  "https",
  "alpn",
  "workers",
  "proxy-headers",
  "forwarded",
  "unix-socket",
  "native",
  "cli",
  "moonbit",
]

description = "A native ASGI server for MoonBit."

preferred_target = "native"

import {
  "moonbitstack/moonasgi@0.11.4",
  "moonbitlang/async@0.22.11",
  "moonbitstack/moonbase@0.5.2",
  "moonbitstack/mooncrypt@0.5.3",
  "moonbitstack/mooncred@0.8.2",
  "moonbitstack/moonjson@0.5.2",
  "moonbitstack/moonlog@0.2.2",
  "moonbitstack/moontls@0.10.5",
  "moonbitstack/moonquic@0.4.2",
  "moonbitstack/moonnet@0.2.3",
  "moonbitstack/moonhttp@0.16.2",
  "moonbitstack/moonurl@0.3.2",
  "moonbitstack/moondate@0.2.2",
  "moonbitstack/moonvar@0.3.2",
}

source = "src"
