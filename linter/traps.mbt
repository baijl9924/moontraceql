// Queries that Tempo v2.9.5 accepts but answers differently from what they say.
// The engine reproduces those answers; these diagnostics explain them.

///|
/// The operator with its operands exchanged: `3 > .n` is `.n < 3`.
fn mirrored(op : @ast.BinaryOp) -> @ast.BinaryOp? {
  match op {
    Lt => Some(Gt)
    LtEq => Some(GtEq)
    Gt => Some(Lt)
    GtEq => Some(LtEq)
    _ => None
  }
}

///|
fn inverse(op : @ast.BinaryOp) -> @ast.BinaryOp? {
  match op {
    Eq => Some(NotEq)
    NotEq => Some(Eq)
    Lt => Some(GtEq)
    LtEq => Some(Gt)
    Gt => Some(LtEq)
    GtEq => Some(Lt)
    RegexEq => Some(NotRegexEq)
    NotRegexEq => Some(RegexEq)
    _ => None
  }
}

///|
fn warn_literal_on_left(
  op : @ast.BinaryOp,
  literal : @ast.FieldExpr,
  attr : @ast.AttributeRef,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
) -> Unit {
  let written = @ast.format_field_expr(Binary(op, literal, Attr(attr)))
  match (op, mirrored(op)) {
    (_, Some(opposite)) => {
      let looked_up = @ast.format_field_expr(Binary(op, Attr(attr), literal))
      let meant = @ast.format_field_expr(Binary(opposite, Attr(attr), literal))
      diags.push({
        severity: Warning,
        code: "W008",
        message: "Tempo v2.9.5 looks up spans for `\{written}` as `\{looked_up}`, so most matches are lost",
        span,
        suggestion: Some("Write `\{meant}`"),
      })
    }
    (RegexEq | NotRegexEq, None) =>
      diags.push({
        severity: Warning,
        code: "W008",
        message: "`\{written}` uses the attribute as the pattern and the literal as the text",
        span,
        suggestion: Some("Put the attribute on the left"),
      })
    _ => ()
  }
}

///|
fn warn_negated_condition(
  op : @ast.BinaryOp,
  condition : @ast.FieldExpr,
  lhs : @ast.FieldExpr,
  rhs : @ast.FieldExpr,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
) -> Unit {
  let suggestion = match inverse(op) {
    Some(opposite) if !(rhs is Literal(Nil)) =>
      Some("Write `\{@ast.format_field_expr(Binary(opposite, lhs, rhs))}`")
    _ => None
  }
  diags.push({
    severity: Warning,
    code: "W009",
    message: "Tempo v2.9.5 looks up only spans where `\{@ast.format_field_expr(condition)}` holds, and the negation then drops them",
    span,
    suggestion,
  })
}

///|
fn is_constant(expr : @ast.FieldExpr) -> Bool {
  !(expr is Empty) && !@semantics.references_span(expr)
}

///|
/// Walks a span filter. `negated` is true below an odd number of negations.
fn lint_conditions(
  expr : @ast.FieldExpr,
  negated : Bool,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
) -> Unit {
  match expr {
    Unary(Not, inner) => lint_conditions(inner, !negated, span, diags)
    Binary(And | Or, lhs, rhs) => {
      lint_conditions(lhs, negated, span, diags)
      lint_conditions(rhs, negated, span, diags)
    }
    Binary(Eq, Binary(_, _, _) as inner, Literal(Bool(expected))) =>
      lint_conditions(inner, negated == expected, span, diags)
    Binary(NotEq, Binary(_, _, _) as inner, Literal(Bool(excluded))) =>
      lint_conditions(inner, negated != excluded, span, diags)
    Binary(op, lhs, rhs) if inverse(op) is Some(_) =>
      match (lhs, rhs) {
        (Attr(attr), literal) if is_constant(literal) => {
          if negated {
            warn_negated_condition(op, expr, lhs, rhs, span, diags)
          }
          lint_float_literal(attr, literal, span, diags)
        }
        (literal, Attr(attr)) if is_constant(literal) =>
          if negated {
            warn_negated_condition(op, expr, lhs, rhs, span, diags)
          } else {
            warn_literal_on_left(op, literal, attr, span, diags)
          }
        _ => ()
      }
    _ => ()
  }
}

///|
fn lint_float_literal(
  attr : @ast.AttributeRef,
  literal : @ast.FieldExpr,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
) -> Unit {
  if literal is Literal(Float(_)) &&
    @semantics.type_of_attr(attr) is Dynamic &&
    attr is (ScopedAttr(_, _) | ParentScopedAttr(_, _) | ParentAttr(_)) {
    diags.push({
      severity: Hint,
      code: "H002",
      message: "A float literal only finds `\{@ast.format_attr_ref(attr)}` values stored as floats; integer values are skipped",
      span,
      suggestion: Some(
        "Add the same comparison with an integer literal if the attribute can hold integers",
      ),
    })
  }
}

///|
/// Finds integer powers, whose operands v2.9.5 exchanges.
fn lint_integer_power(
  expr : @ast.FieldExpr,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
) -> Unit {
  match expr {
    Unary(_, inner) => lint_integer_power(inner, span, diags)
    Binary(op, lhs, rhs) => {
      lint_integer_power(lhs, span, diags)
      lint_integer_power(rhs, span, diags)
      if op == Pow &&
        (lhs is Literal(Int(_)) || rhs is Literal(Int(_))) &&
        !(lhs is Literal(Float(_)) || rhs is Literal(Float(_))) {
        diags.push({
          severity: Warning,
          code: "W010",
          message: "Tempo v2.9.5 exchanges the operands of an integer power, so `2 ^ 3` is 9; this affects `\{@ast.format_field_expr(expr)}`",
          span,
          suggestion: Some("Use a float operand, such as `3.0`"),
        })
      }
    }
    _ => ()
  }
}

///|
fn has_structural_join(expr : @ast.SpansetExpr) -> Bool {
  match expr {
    BinarySpanset(Union | Or, lhs, rhs, _) =>
      has_structural_join(lhs) || has_structural_join(rhs)
    BinarySpanset(_, _, _, _) => true
    _ => false
  }
}

///|
/// A structural join over groups gives a different answer on every run.
fn lint_grouped_join(
  expr : @ast.SpansetExpr,
  span : @lexer.SourceSpan,
  diags : Array[Diagnostic],
) -> Unit {
  if has_structural_join(expr) {
    diags.push({
      severity: Warning,
      code: "W011",
      message: "Tempo v2.9.5 gives varying answers when a structural join follows `by(...)`",
      span,
      suggestion: Some("Add `| coalesce()` before the join"),
    })
  }
}
