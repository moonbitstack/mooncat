name = "moonbitstack/mooncat"

version = "0.21.10"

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
  "moonbitstack/moonasgi@0.13.4",
  "moonbitlang/async@0.22.11",
  "moonbitstack/moonbase@0.5.3",
  "moonbitstack/mooncrypt@0.5.3",
  "moonbitstack/mooncred@0.9.1",
  "moonbitstack/moonjson@0.5.3",
  "moonbitstack/moonlog@0.5.1",
  "moonbitstack/moontls@0.10.7",
  "moonbitstack/moonquic@0.4.2",
  "moonbitstack/moonnet@0.4.1",
  "moonbitstack/moonsync@0.0.2",
  "moonbitstack/moonhttp@0.16.3",
  "moonbitstack/moonurl@0.3.3",
  "moonbitstack/moondate@0.2.3",
  "moonbitstack/moonvar@0.3.4",
  "moonbitstack/mooncli@0.0.1",
}

source = "src"
