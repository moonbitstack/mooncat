name = "moonbitstack/mooncat"

version = "0.26.0"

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
  "granian",
  "h3spec",
  "autobahn",
]

description = "A native ASGI server for MoonBit."

preferred_target = "native"

import {
  "moonbitstack/moonasgi@0.16.0",
  "moonbitlang/async@0.22.11",
  "moonbitstack/moonbase@0.9.0",
  "moonbitstack/mooncrypt@0.9.0",
  "moonbitstack/mooncred@0.12.0",
  "moonbitstack/moonjson@0.8.0",
  "moonbitstack/moonlog@0.8.0",
  "moonbitstack/moontls@0.13.0",
  "moonbitstack/moonquic@0.7.0",
  "moonbitstack/moonnet@0.7.0",
  "moonbitstack/moonsync@0.4.0",
  "moonbitstack/moonhttp@0.20.0",
  "moonbitstack/moonurl@0.5.0",
  "moonbitstack/moondate@0.6.0",
  "moonbitstack/moonvar@0.6.0",
  "moonbitstack/mooncli@0.4.0",
  "moonbitstack/moonknob@0.5.0",
  "moonbitstack/moonip@0.4.0",
  "moonbitstack/moonward@0.5.0",
  "moonbitstack/moonseed@0.4.0",
}

source = "src"
