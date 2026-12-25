name = "moonbitstack/mooncat"

version = "0.24.3"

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
  "moonbitstack/moonasgi@0.15.2",
  "moonbitlang/async@0.22.11",
  "moonbitstack/moonbase@0.7.0",
  "moonbitstack/mooncrypt@0.7.1",
  "moonbitstack/mooncred@0.10.1",
  "moonbitstack/moonjson@0.6.1",
  "moonbitstack/moonlog@0.6.1",
  "moonbitstack/moontls@0.11.1",
  "moonbitstack/moonquic@0.5.1",
  "moonbitstack/moonnet@0.5.1",
  "moonbitstack/moonsync@0.3.1",
  "moonbitstack/moonhttp@0.18.1",
  "moonbitstack/moonurl@0.4.1",
  "moonbitstack/moondate@0.3.0",
  "moonbitstack/moonvar@0.4.0",
  "moonbitstack/mooncli@0.2.1",
}

source = "src"
