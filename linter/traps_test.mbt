///|
fn traps(
  query : String,
  dialect~ : @semantics.Dialect = Tempo295,
) -> String raise {
  let found : Array[String] = []
  for d in @linter.lint(@parser.parse(query), dialect~) {
    if d.code is ("W008" | "W009" | "W010" | "W011" | "H002") {
      found.push("\{d.code} \{d.suggestion.unwrap_or("-")}")
    }
  }
  found.join("; ")
}

///|
test "W008: a literal on the left loses matches" {
  assert_eq(traps("{ 3 > span.n }"), "W008 Write `span.n < 3`")
  assert_eq(traps("{ 100ms <= duration }"), "W008 Write `duration >= 100ms`")
  assert_eq(
    traps("{ \"a.*\" =~ span.n }"),
    "W008 Put the attribute on the left",
  )
  assert_eq(traps("{ 3 = span.n }"), "")
  assert_eq(traps("{ span.n < 3 }"), "")
  assert_eq(traps("{ 3 > span.n }", dialect=Extended), "")
}

///|
test "W009: negating a comparison finds nothing" {
  assert_eq(traps("{ !(status = ok) }"), "W009 Write `status != ok`")
  assert_eq(
    traps("{ kind = server && !(name =~ \"a.*\") }"),
    "W009 Write `name !~ \"a.*\"`",
  )
  assert_eq(traps("{ !(span.n != nil) }"), "W009 -")
  assert_eq(traps("{ (span.n < 3) = false }"), "W009 Write `span.n >= 3`")
  assert_eq(traps("{ !!(status = ok) }"), "")
  assert_eq(traps("{ (span.n < 3) != false }"), "")
  assert_eq(traps("{ !(span.n = span.m) }"), "")
}

///|
test "W010, W011 and H002: integer powers, grouped joins, float literals" {
  assert_eq(
    traps("{ span.n ^ 2 = 4 }"),
    "W010 Use a float operand, such as `3.0`",
  )
  assert_eq(traps("{ 2.0 ^ 3 = 8 }"), "")
  assert_eq(
    traps("{} | by(kind) | {} > {}"),
    "W011 Add `| coalesce()` before the join",
  )
  assert_eq(traps("{} | by(kind) | coalesce() | {} > {}"), "")
  assert_eq(traps("{} | by(kind) | {} && {}"), "")
  assert_eq(
    traps("{ span.price > 1.5 }"),
    "H002 Add the same comparison with an integer literal if the attribute can hold integers",
  )
  assert_eq(traps("{ span.price > 1 }"), "")
}
