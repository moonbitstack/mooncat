name = "moonbitstack/mooncat"

version = "0.24.0"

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
  "moonbitstack/moonasgi@0.15.0",
  "moonbitlang/async@0.22.11",
  "moonbitstack/moonbase@0.6.0",
  "moonbitstack/mooncrypt@0.5.5",
  "moonbitstack/mooncred@0.9.3",
  "moonbitstack/moonjson@0.5.5",
  "moonbitstack/moonlog@0.5.4",
  "moonbitstack/moontls@0.10.9",
  "moonbitstack/moonquic@0.4.4",
  "moonbitstack/moonnet@0.4.3",
  "moonbitstack/moonsync@0.2.1",
  "moonbitstack/moonhttp@0.17.0",
  "moonbitstack/moonurl@0.3.5",
  "moonbitstack/moondate@0.2.3",
  "moonbitstack/moonvar@0.3.5",
  "moonbitstack/mooncli@0.1.2",
}

source = "src"
