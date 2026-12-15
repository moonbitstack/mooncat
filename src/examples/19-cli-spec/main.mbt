// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn main {
  try {
    let spec = @cli.cli_spec()
    let config : Map[String, String] = Map([
      ("host", "0.0.0.0"),
      ("port", "9001"),
    ])
    let env : Map[String, String] = Map([("MOONCAT_PORT", "9002")])
    let outcome = @cli.parse_spec(["--port", "9003", "--h2c"], env~, config~)
    match outcome {
      Run(plan) =>
        println(
          "cli_spec: \{spec.name} host=\{plan.config.host} port=\{plan.config.port} h2c=\{plan.h2c}",
        )
      Help(_) | Version(_) => println("help or version")
    }
    let bash = @cli.completions(@mooncli.Shell::Bash)
    println("bash completions: \{bash.length()} chars")
  } catch {
    err => {
      let msg = err.to_string()
      println("error: \{msg}")
    }
  }
}
