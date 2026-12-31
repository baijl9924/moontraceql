///|
test "explain: a negated comparison and a literal on the left find nothing" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  let query = "{ !(span:status = ok) && 400 <= span.http.status_code }"
  guard @moontraceql.explain(store, query) is Some(explanation) else {
    fail("Expected an explanation")
  }
  assert_eq(explanation.tempo_spans, 0)
  assert_eq(explanation.literal_spans, 1)
  assert_eq(explanation.reasons.map(d => d.code), ["W009", "W008"])
  inspect(
    explanation,
    content=(
      #|Read literally, this query matches 1 span(s); Tempo v2.9.5 returns 0:
      #|  [warning W009] line 1, col 1: Tempo v2.9.5 looks up only spans where `status = ok` holds, and the negation then drops them (suggestion: Write `status != ok`)
      #|  [warning W008] line 1, col 1: Tempo v2.9.5 looks up spans for `400 <= span.http.status_code` as `span.http.status_code <= 400`, so most matches are lost (suggestion: Write `span.http.status_code >= 400`)
    ),
  )
}

///|
test "explain: silent when both readings agree or the query is a metric" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  for
    query in [
      "{ span:status != ok && span.http.status_code >= 400 }", "{ !(span:status = ok) } | rate()",
      "{ !(name = nosuch) }", "{ !(name != nil) }",
    ] {
    let explanation = @moontraceql.explain(store, query) catch { _ => None }
    assert_true(explanation is None)
  }
}

///|
test "query_report: the explanation follows the answer in text and JSON" {
  let store = @moontraceql.parse_otlp_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  let query = "{ !(span:status = ok) }"
  let text = @moontraceql.query_report(store, query)
  assert_true(text.has_prefix("Matched 0 trace(s):"))
  assert_true(text.contains("matches 5 span(s); Tempo v2.9.5 returns 0:"))
  let json = @json.parse(@moontraceql.query_report(store, query, json=true))
  guard json is { "explanation": { "literal_spans": Number(5, ..), .. }, .. } else {
    fail("Expected the explanation in \{json.stringify()}")
  }
  assert_false(
    @moontraceql.query_report(store, query, dialect=Extended).contains("Tempo"),
  )
}
