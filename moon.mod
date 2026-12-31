name = "moonbitstack/mooncat"

version = "0.26.2"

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
  "moonbitstack/moonasgi@0.16.2",
  "moonbitlang/async@0.22.11",
  "moonbitstack/moonbase@0.9.0",
  "moonbitstack/mooncrypt@0.9.1",
  "moonbitstack/mooncred@0.12.1",
  "moonbitstack/moonjson@0.8.1",
  "moonbitstack/moonlog@0.8.2",
  "moonbitstack/moontls@0.13.1",
  "moonbitstack/moonquic@0.7.1",
  "moonbitstack/moonnet@0.7.1",
  "moonbitstack/moonsync@0.4.1",
  "moonbitstack/moonhttp@0.20.1",
  "moonbitstack/moonurl@0.5.1",
  "moonbitstack/moondate@0.6.1",
  "moonbitstack/moonvar@0.6.0",
  "moonbitstack/mooncli@0.4.1",
  "moonbitstack/moonknob@0.5.1",
  "moonbitstack/moonip@0.5.0",
  "moonbitstack/moonward@0.5.1",
  "moonbitstack/moonseed@0.4.0",
}

source = "src"
