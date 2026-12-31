// The command line without its input and output, shared by cmd/cli and cmd/main:
// `parse` reads the arguments and `Command::run` produces the text to print.

///|
/// What a command prints and the exit status of the process.
#derive(Eq, Debug)
pub(all) struct Outcome {
  text : String
  exit_code : Int32
}

///|
priv enum Action {
  Demo
  Help
  Stats
  Query(String)
  Lint(String)
  Fmt(String)
  Links(String?)
  Diff(String, String)
  Waterfall(String?)
}

///|
/// How many traces `query --expect` wants to match.
priv enum Expectation {
  Some_
  Exactly(Int32)
}

///|
/// A parsed command line.
pub struct Command {
  priv action : Action
  priv json : Bool
  priv strict : Bool
  priv dialect : @tql.Dialect
  priv step_ns : Int64?
  priv empty_buckets : @engine.EmptyBucketPolicy
  priv expect : Expectation?
  /// The trace file to read. The built-in traces are used without one.
  file : String?
}

///|
/// A command line that cannot be understood.
priv suberror UsageError {
  UsageError(String)
}

///|
let names : Array[String] = [
  "demo", "stats", "query", "links", "diff", "lint", "fmt", "waterfall", "help",
  "--help", "-h",
]

///|
/// The arguments from the command on. How many come before it depends on the
/// target: Node.js passes its own path and the script.
fn from_command(args : Array[String]) -> ArrayView[String] {
  for i in 0..<args.length() {
    if names.contains(args[i]) {
      return args[i:]
    }
    if i > 0 && !args[i].has_suffix("js") {
      return args[i:]
    }
  }
  args[args.length():]
}

///|
/// Parses the arguments of the process. Errors are reported by the outcome.
pub fn parse(args : Array[String]) -> Result[Command, Outcome] {
  let args = from_command(args)
  let json = args.contains("--json")
  Ok(parse_command(args, json)) catch {
    UsageError(message) => Err(failure(json, message))
  }
}

///|
fn parse_command(
  args : ArrayView[String],
  json : Bool,
) -> Command raise UsageError {
  guard args is [name, .. rest] else {
    return {
      action: Demo,
      json,
      strict: false,
      dialect: Tempo295,
      step_ns: None,
      empty_buckets: Auto,
      expect: None,
      file: None,
    }
  }
  let mut strict = false
  let mut dialect : @tql.Dialect = Tempo295
  let mut step_ns = None
  let mut empty_buckets : @engine.EmptyBucketPolicy = Auto
  let mut expect = None
  let mut file = None
  let operands : Array[String] = []
  for rest = rest {
    match rest {
      ["--json", .. rest] => continue rest
      ["--strict", .. rest] => {
        strict = true
        continue rest
      }
      ["--file" | "-f", path, .. rest] if !path.has_prefix("-") => {
        file = Some(path)
        continue rest
      }
      ["--dialect", value, .. rest] if @tql.Dialect::from_str(value) is Some(d) => {
        dialect = d
        continue rest
      }
      ["--step", value, .. rest] => {
        step_ns = Some(@tql.parse_duration_ns(value)) catch {
          _ =>
            raise UsageError(
              "`--step` needs a duration such as `1s` or `500ms`",
            )
        }
        continue rest
      }
      ["--empty-buckets", value, .. rest] if @engine.EmptyBucketPolicy::from_str(
          value,
        )
        is Some(policy) => {
        empty_buckets = policy
        continue rest
      }
      ["--expect", value, .. rest] => {
        expect = Some(parse_expectation(value))
        continue rest
      }
      ["--file" | "-f" as flag, ..] =>
        raise UsageError("`\{flag}` needs a file path")
      ["--dialect", ..] =>
        raise UsageError("`--dialect` needs `tempo-2.9.5` or `extended`")
      ["--step", ..] =>
        raise UsageError("`--step` needs a duration such as `1s` or `500ms`")
      ["--empty-buckets", ..] =>
        raise UsageError("`--empty-buckets` needs `auto`, `null` or `zero`")
      ["--expect", ..] =>
        raise UsageError(
          "`--expect` needs `some`, `none` or a number of traces",
        )
      [flag, ..] if flag.has_prefix("--") =>
        raise UsageError("Unknown option `\{flag}`")
      [operand, .. rest] => {
        operands.push(operand)
        continue rest
      }
      [] => break
    }
  }
  let action = match (name, operands) {
    ("demo", []) => Demo
    ("help" | "--help" | "-h", _) => Help
    ("stats", []) => Stats
    ("query", [query]) => Query(query)
    ("lint", [query]) => Lint(query)
    ("fmt", [query]) => Fmt(query)
    ("links", []) => Links(None)
    ("links", [trace]) => Links(Some(trace))
    ("diff", [baseline, candidate]) => Diff(baseline, candidate)
    ("waterfall", []) => Waterfall(None)
    ("waterfall", [trace]) => Waterfall(Some(trace))
    ("query" | "lint" | "fmt", _) =>
      raise UsageError(
        "`\{name}` needs one query, quoted: \{name} '{ status = error }'",
      )
    ("diff", _) =>
      raise UsageError("`diff` needs a baseline and a candidate trace")
    _ if names.contains(name) =>
      raise UsageError("Too many arguments for `\{name}`")
    _ => raise UsageError("Unknown command `\{name}`; try `help`")
  }
  { action, json, strict, dialect, step_ns, empty_buckets, expect, file, }
}

///|
fn parse_expectation(value : String) -> Expectation raise UsageError {
  match value {
    "some" => Some_
    "none" => Exactly(0)
    _ =>
      Exactly(@string.parse_int(value, radix=10)) catch {
        _ =>
          raise UsageError(
            "`--expect` needs `some`, `none` or a number of traces",
          )
      }
  }
}

///|
fn success(text : String) -> Outcome {
  { text, exit_code: 0, }
}

///|
/// The outcome of a command that could not be carried out.
pub fn failure(json : Bool, message : String) -> Outcome {
  let text = if json {
    Json::object(
      Map([("ok", Json::boolean(false)), ("error", Json::string(message))]),
    ).stringify()
  } else {
    "Error: \{message}"
  }
  { text, exit_code: 1, }
}

///|
/// Runs the command on the content of `file`, or on the built-in traces.
pub fn Command::run(self : Command, content : String?) -> Outcome {
  let answer : Result[Outcome, String] = Ok(self.answer(content)) catch {
    error => Err("\{error}")
  }
  match answer {
    Ok(outcome) => outcome
    Err(message) => failure(self.json, message)
  }
}

///|
/// Reports that `file` could not be read.
pub fn Command::unreadable(self : Command, reason : String) -> Outcome {
  failure(self.json, "Cannot read `\{self.file.unwrap_or("")}`: \{reason}")
}

///|
fn Command::answer(self : Command, content : String?) -> Outcome raise {
  let store = () => {
    let text = match content {
      Some(text) => text
      None => @tql.extended_otlp_ndjson_dataset()
    }
    @tql.parse_traces_auto(text, strict=self.strict)
  }
  match self.action {
    Help => success(usage)
    Demo => success(demo())
    Stats => {
      let store = store()
      self.show(@tql.store_stats_to_json(store), () => {
        @tql.render_store_stats(store)
      })
    }
    Fmt(query) => success(@tql.format_query(query))
    Lint(query) => self.lint(query)
    Query(query) => self.query(store(), query)
    Links(None) => {
      let links = @tql.resolve_all_links(store())
      self.show(@tql.all_links_to_json(links), () => {
        @tql.render_all_links(links)
      })
    }
    Links(Some(id)) => {
      guard @tql.resolve_trace_links(store(), id) is Some(report) else {
        return self.missing_trace(id)
      }
      self.show(@tql.trace_links_to_json(report), () => {
        @tql.render_trace_links(report)
      })
    }
    Diff(baseline, candidate) => {
      let store = store()
      guard store.get_trace(baseline) is Some(from) else {
        return self.missing_trace(baseline)
      }
      guard store.get_trace(candidate) is Some(to) else {
        return self.missing_trace(candidate)
      }
      let report = @tql.diff_traces(from, to)
      self.show(@tql.trace_diff_to_json(report), () => {
        @tql.render_trace_diff(report)
      })
    }
    Waterfall(id) => {
      let store = store()
      let id = match (id, store.traces) {
        (Some(id), _) => id
        (None, [first, ..]) => first.trace_id
        (None, []) => return failure(self.json, "The file has no traces")
      }
      guard store.get_trace(id) is Some(trace) else {
        return self.missing_trace(id)
      }
      self.show(@tql.trace_waterfall_to_json(trace), () => {
        let path = @tql.render_critical_path(@tql.critical_path(trace))
        "\{path}\n\{@tql.render_waterfall(trace)}"
      })
    }
  }
}

///|
fn Command::missing_trace(self : Command, id : String) -> Outcome {
  failure(self.json, "Trace `\{id}` not found")
}

///|
fn Command::show(self : Command, json : Json, text : () -> String) -> Outcome {
  success(if self.json { json.stringify() } else { text() })
}

///|
fn Command::lint(self : Command, query : String) -> Outcome raise {
  let found = @tql.lint_query(query, dialect=self.dialect)
  let text = if self.json {
    @tql.diagnostics_to_json(found).stringify()
  } else if found.is_empty() {
    "OK: 0 diagnostics found."
  } else {
    found.map(d => "\{d}").join("\n")
  }
  { text, exit_code: if @linter.has_errors(found) { 1 } else { 0 }, }
}

///|
fn Command::query(
  self : Command,
  store : @model.TraceStore,
  query : String,
) -> Outcome raise {
  let found = @tql.lint_query(query, dialect=self.dialect)
  if @linter.has_errors(found) {
    let text = if self.json {
      Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("diagnostics", @tql.diagnostics_to_json(found)),
        ]),
      ).stringify()
    } else {
      "The query is not valid:\n" + found.map(d => "  \{d}").join("\n")
    }
    return { text, exit_code: 1, }
  }
  if self.step_ns is Some(step_ns) {
    let result = @tql.execute_range(
      store,
      query,
      step_ns~,
      empty_policy=self.empty_buckets,
      dialect=self.dialect,
    )
    return self.show(@tql.range_metrics_to_json(result), () => {
      @tql.render_range_metrics(result)
    })
  }
  let text = @tql.query_report(
    store,
    query,
    dialect=self.dialect,
    json=self.json,
  )
  guard self.expect is Some(expect) else { return success(text) }
  guard @tql.execute(store, query, dialect=self.dialect) is TraceResults(traces) else {
    return failure(self.json, "`--expect` needs a search, not a metrics query")
  }
  let count = traces.length()
  match expect {
    Exactly(n) if n == count => success(text)
    Some_ if count > 0 => success(text)
    _ => {
      let wanted = match expect {
        Some_ => "at least 1 trace"
        Exactly(n) => "\{n} trace(s)"
      }
      if self.json {
        { text, exit_code: 1, }
      } else {
        { text: "\{text}\nExpected \{wanted}, found \{count}", exit_code: 1, }
      }
    }
  }
}
