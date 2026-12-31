///|
/// Why Tempo v2.9.5 answers a query differently than its text suggests.
pub(all) struct Explanation {
  /// Spans that Tempo returns
  tempo_spans : Int32
  /// Spans that satisfy the query when every span is evaluated as written
  literal_spans : Int32
  /// The diagnostics that describe the cause
  reasons : Array[@linter.Diagnostic]
}

///|
pub impl Show for Explanation with fn output(self, logger) {
  logger.write_string(
    "Read literally, this query matches \{self.literal_spans} span(s); Tempo v2.9.5 returns \{self.tempo_spans}:",
  )
  for reason in self.reasons {
    logger.write_string("\n  \{reason}")
  }
}

///|
fn matched_spans(output : @engine.EvalOutput) -> Array[String]? {
  guard output is TraceResults(traces) else { return None }
  let spans : Array[String] = []
  for t in traces {
    for id in t.matched_span_ids {
      spans.push("\{t.trace_id}/\{id}")
    }
  }
  Some(spans)
}

///|
/// Compares Tempo's answer to a search with the literal reading of its text.
/// `None` when they agree, when nothing explains the difference, and for metrics
/// queries.
pub fn explain(
  store : @model.TraceStore,
  query_source : String,
) -> Explanation? raise QueryError {
  let query = compile_query(query_source)
  let reasons = query.diagnostics.filter(d => {
    d.code is ("W008" | "W009" | "W010" | "H002")
  })
  guard !reasons.is_empty() &&
    matched_spans(execute_compiled(store, query)) is Some(tempo) else {
    return None
  }
  let literal = matched_spans(execute(store, query_source, dialect=Extended)) catch {
    // Read literally, the query can also fail on these spans
    _ => return None
  }
  guard literal is Some(literal) && literal != tempo else { return None }
  Some({
    tempo_spans: tempo.length(),
    literal_spans: literal.length(),
    reasons,
  })
}

///|
fn Explanation::to_json(self : Explanation) -> Json {
  Json::object(
    Map([
      ("tempo_spans", Json::number(self.tempo_spans.to_double())),
      ("literal_spans", Json::number(self.literal_spans.to_double())),
      ("reasons", diagnostics_to_json(self.reasons)),
    ]),
  )
}

///|
/// JSON form of `explain`, or `null`.
pub fn explain_json(store : @model.TraceStore, query_source : String) -> Json {
  let explanation = explain(store, query_source) catch { _ => None }
  match explanation {
    Some(explanation) => explanation.to_json()
    None => Json::null()
  }
}

///|
/// What a command line prints for a query: its answer as text or JSON, with an
/// explanation when Tempo reads the query differently than it looks.
pub fn query_report(
  store : @model.TraceStore,
  query_source : String,
  dialect~ : Dialect = Tempo295,
  json~ : Bool = false,
) -> String raise QueryError {
  let output = execute(store, query_source, dialect~)
  let explanation = match dialect {
    Tempo295 => explain(store, query_source)
    Extended => None
  }
  if json {
    let answer = eval_output_to_json(output)
    if explanation is Some(explanation) && answer is Object(members) {
      members["explanation"] = explanation.to_json()
    }
    answer.stringify()
  } else {
    match explanation {
      Some(explanation) => "\{render_eval_output(output)}\n\{explanation}\n"
      None => render_eval_output(output)
    }
  }
}
