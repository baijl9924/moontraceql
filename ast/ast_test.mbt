///|
test "format_field_expr preserves minimal necessary parentheses" {
  let a : @ast.FieldExpr = Attr(IntrinsicRef(Duration))
  let b : @ast.FieldExpr = Literal(Duration(10_000_000L))
  let c : @ast.FieldExpr = Literal(Int(2L))
  let expr : @ast.FieldExpr = Binary(Mul, Binary(Add, a, b), c)
  assert_eq(@ast.format_field_expr(expr), "(duration + 10ms) * 2")
}

///|
test "format_spanset formats empty selector and parenthesized union" {
  let sp = @lexer.SourceSpan::new(0, 2, 1, 1)
  let empty : @ast.SpansetExpr = Selector(Empty, sp)
  assert_eq(@ast.format_spanset(empty), "{}")
  let left : @ast.SpansetExpr = Selector(
    Binary(Eq, Attr(IntrinsicRef(Status)), Literal(Status(Error))),
    sp,
  )
  let right : @ast.SpansetExpr = Selector(
    Binary(Gt, Attr(IntrinsicRef(Duration)), Literal(Duration(1_000_000_000L))),
    sp,
  )
  let combined : @ast.SpansetExpr = BinarySpanset(
    Descendant,
    BinarySpanset(Or, left, right, sp),
    empty,
    sp,
  )
  assert_eq(
    @ast.format_spanset(combined),
    "({ status = error } || { duration > 1s }) >> {}",
  )
}

///|
test "format_literal escapes special string characters" {
  assert_eq(
    @ast.format_literal(Str("line1\n\"quoted\"\\end")),
    "\"line1\\n\\\"quoted\\\"\\\\end\"",
  )
}
