///|
fn outcome(args : Array[String], content? : String) -> @command.Outcome {
  match @command.parse(args) {
    Ok(command) => command.run(content)
    Err(outcome) => outcome
  }
}

///|
test "the command is found whatever precedes it" {
  let expected = outcome(["fmt", "{true}"])
  assert_eq(expected, { text: "{ true }", exit_code: 0, })
  assert_eq(outcome(["cli.exe", "fmt", "{true}"]), expected)
  assert_eq(outcome(["/bin/node", "/tmp/main.js", "fmt", "{true}"]), expected)
}

///|
test "without arguments, the demo runs" {
  for
    args in (
      [[], ["cli.exe"], ["node", "main.js"], ["demo"]] : Array[Array[String]]) {
    let demo = outcome(args)
    assert_eq(demo.exit_code, 0)
    assert_true(demo.text.has_prefix("--- Built-in traces ---"))
    assert_true(demo.text.contains("Tempo v2.9.5 returns 0"))
  }
}

///|
test "mistakes on the command line are explained" {
  let cases : Array[(Array[String], String)] = [
    (["cli", "serch"], "Unknown command `serch`; try `help`"),
    (["query"], "`query` needs one query, quoted: query '{ status = error }'"),
    (
      ["query", "{}", "--step", "soon"],
      "`--step` needs a duration such as `1s` or `500ms`",
    ),
    (
      ["query", "{}", "--dialect", "loki"],
      "`--dialect` needs `tempo-2.9.5` or `extended`",
    ),
    (["query", "{}", "--file"], "`--file` needs a file path"),
    (
      ["query", "{}", "--expect", "few"],
      "`--expect` needs `some`, `none` or a number of traces",
    ),
    (["stats", "--jsno"], "Unknown option `--jsno`"),
    (["stats", "extra"], "Too many arguments for `stats`"),
    (
      ["diff", "tr-checkout-200"],
      "`diff` needs a baseline and a candidate trace",
    ),
    (["diff", "tr-checkout-200", "nosuch"], "Trace `nosuch` not found"),
    (["waterfall", "nosuch"], "Trace `nosuch` not found"),
  ]
  for one in cases {
    let (args, message) = one
    assert_eq(outcome(args), { text: "Error: \{message}", exit_code: 1, })
  }
  assert_eq(outcome(["stats", "extra", "--json"]), {
    text: "{\"ok\":false,\"error\":\"Too many arguments for `stats`\"}",
    exit_code: 1,
  })
}

///|
test "--expect turns a query into a check" {
  let errors = "{ span:status = error }"
  let status = (args : Array[String]) => outcome(args).exit_code
  assert_eq(status(["query", errors, "--expect", "some"]), 0)
  assert_eq(status(["query", errors, "--expect", "3"]), 0)
  assert_eq(status(["query", errors, "--expect", "none"]), 1)
  assert_eq(status(["query", "{ name = \"nosuch\" }", "--expect", "none"]), 0)
  assert_eq(status(["query", "{ name = \"nosuch\" }", "--expect", "some"]), 1)
  assert_true(
    outcome(["query", errors, "--expect", "2"]).text.contains(
      "Expected 2 trace(s), found 3",
    ),
  )
  assert_true(
    outcome(["query", "{} | rate()", "--expect", "2"]).text.contains(
      "needs a search",
    ),
  )
}

///|
test "every command answers as text and as JSON" {
  let commands : Array[(Array[String], String)] = [
    (["stats"], "5 traces, 21 spans"),
    (["query", "{ name = \"jwt.verify\" }"], "Matched 2 trace(s)"),
    (
      ["query", "{} | rate() by (status)", "--step", "2s"],
      "Metric (range): rate",
    ),
    (
      ["query", "{ parent.name != nil }", "--dialect", "extended"],
      "Matched 5 trace(s)",
    ),
    (["lint", "{ .a =~ \".*\" }"], "W004"),
    (["links"], "tr-agent-fast"),
    (["links", "tr-agent-guardrail"], "tr-agent-fast"),
    (["diff", "tr-checkout-200", "tr-checkout-502"], "tr-checkout-502"),
    (["waterfall", "tr-checkout-502"], "postgres-ledger"),
  ]
  for one in commands {
    let (args, expected) = one
    let text = outcome(args)
    assert_eq(text.exit_code, 0)
    if !text.text.contains(expected) {
      fail("\{args.join(" ")} printed:\n\{text.text}")
    }
    let json = outcome(args + ["--json"])
    assert_eq(json.exit_code, 0)
    ignore(@json.parse(json.text))
  }
}

///|
test "queries that Tempo rejects fail with their diagnostics" {
  let rejected = outcome(["query", "{ duration > \"slow\" }"])
  assert_eq(rejected.exit_code, 1)
  assert_true(rejected.text.contains("E003"))
  assert_eq(outcome(["lint", "{ duration > \"slow\" }"]).exit_code, 1)
  assert_eq(outcome(["lint", "{ duration > 1s }"]), {
    text: "OK: 0 diagnostics found.",
    exit_code: 0,
  })
}

///|
test "the content of the file replaces the built-in traces" {
  let content = @tql.sample_jaeger_dataset()
  let stats = outcome(["stats", "--file", "a.json", "--strict"], content~)
  assert_true(stats.text.contains("2 traces"))
  assert_eq(outcome(["stats", "--file", "a.json"], content="{").exit_code, 1)
  guard @command.parse(["stats", "--file", "a.json"]) is Ok(command) else {
    fail("Expected a command")
  }
  assert_eq(command.file, Some("a.json"))
  assert_eq(command.unreadable("no such file"), {
    text: "Error: Cannot read `a.json`: no such file",
    exit_code: 1,
  })
}
