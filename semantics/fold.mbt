///|
/// Replaces every subexpression without attributes by its value, bottom-up.
/// Tempo does this while parsing, so a constant integer division by zero is a
/// query error and `by(.n + 2 ^ 3)` groups under the label `by(.n + 9)`.
pub fn fold_constants(
  expr : @ast.FieldExpr,
  dialect : Dialect,
  cache : RegexCache,
) -> @ast.FieldExpr raise SemanticError {
  match expr {
    Empty | Literal(_) | Attr(_) => expr
    Unary(op, inner) =>
      match fold_constants(inner, dialect, cache) {
        Literal(v) =>
          Literal(apply_unary(op, v, () => @ast.format_field_expr(expr)))
        folded => Unary(op, folded)
      }
    Binary(op, lhs, rhs) => {
      let l = fold_constants(lhs, dialect, cache)
      let r = fold_constants(rhs, dialect, cache)
      match (op, l, r) {
        (Eq | NotEq, Literal(Nil), Literal(Nil)) => Literal(Bool(false))
        (NotEq, Literal(_), Literal(Nil)) => Literal(Bool(true))
        (_, Literal(a), Literal(b)) if !(b is Nil) =>
          Literal(apply_binary(op, a, b, dialect, cache))
        _ => Binary(op, l, r)
      }
    }
  }
}

///|
/// True when the expression reads at least one attribute or intrinsic.
pub fn references_span(expr : @ast.FieldExpr) -> Bool {
  match expr {
    Empty | Literal(_) => false
    Attr(_) => true
    Unary(_, inner) => references_span(inner)
    Binary(_, lhs, rhs) => references_span(lhs) || references_span(rhs)
  }
}
