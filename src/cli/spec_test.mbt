// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "parse_spec applies Config < Env < Cli precedence and preserves base" {
  let config : Map[String, String] = Map([
    ("host", "0.0.0.0"),
    ("port", "9001"),
    ("workers", "2"),
  ])
  let env : Map[String, String] = Map([
    ("MOONCAT_PORT", "9002"),
    ("MOONCAT_BACKLOG", "1024"),
  ])
  let outcome = @cli.parse_spec(["--port", "9003", "--h2c"], env~, config~)
  guard outcome is Run(plan) else { fail("expected Run") }
  assert_eq(plan.config.host, "0.0.0.0")
  assert_eq(plan.config.port, 9003)
  assert_eq(plan.config.workers, 2)
  assert_eq(plan.config.backlog, 1024)
  assert_true(plan.h2c)
  assert_false(plan.http3)
}

///|
test "parse_spec returns Help, Version, and generates shell completions" {
  guard @cli.parse_spec(["--help"]) is Help(help) else { fail("expected Help") }
  assert_true(help.contains("mooncat"))
  guard @cli.parse_spec(["--version"]) is Version(ver) else {
    fail("expected Version")
  }
  assert_true(ver.contains("0.21.9"))
  let bash = @cli.completions(@mooncli.Shell::Bash)
  assert_true(bash.contains("mooncat"))
  assert_true(@cli.completions(@mooncli.Shell::Pwsh).contains("mooncat"))
}

///|
test "parse_spec rejects http3 without TLS, partial certs, and invalid port" {
  let no_tls = Some(@cli.parse_spec(["--http3"])) catch { _ => None }
  assert_true(no_tls is None)

  let partial_cert = Some(@cli.parse_spec(["--ssl-certfile", "cert.pem"])) catch {
    _ => None
  }
  assert_true(partial_cert is None)

  let bad_port = Some(@cli.parse_spec(["--port", "abc"])) catch { _ => None }
  assert_true(bad_port is None)
}
