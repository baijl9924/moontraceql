///|
/// Static type of a field expression. `Dynamic` is an attribute whose type is
/// only known per span.
#derive(Eq, Debug)
pub(all) enum StaticType {
  Dynamic
  TString
  TInt
  TFloat
  TDuration
  TBool
  TStatus
  TKind
  TNil
}

///|
pub fn StaticType::is_numeric(self : StaticType) -> Bool {
  match self {
    TInt | TFloat | TDuration | Dynamic => true
    _ => false
  }
}

///|
pub fn StaticType::is_boolean(self : StaticType) -> Bool {
  match self {
    TBool | Dynamic => true
    _ => false
  }
}

///|
fn StaticType::is_textual(self : StaticType) -> Bool {
  match self {
    TString | Dynamic => true
    _ => false
  }
}

///|
pub fn type_of_value(v : @model.AttrValue) -> StaticType {
  match v {
    Str(_) => TString
    Int(_) => TInt
    Float(_) => TFloat
    Bool(_) => TBool
    Duration(_) => TDuration
    Status(_) => TStatus
    Kind(_) => TKind
    Nil => TNil
    Array(_) | KvList(_) | Bytes(_) => Dynamic
  }
}

///|
pub fn type_of_intrinsic(intr : @ast.Intrinsic) -> StaticType {
  match intr {
    Duration | TraceDuration | EventTimeSinceStart => TDuration
    Status => TStatus
    Kind => TKind
    NestedSetLeft | NestedSetRight | NestedSetParent | ChildCount => TInt
    Name
    | StatusMessage
    | SpanId
    | ParentId
    | TraceId
    | RootName
    | RootServiceName
    | EventName
    | LinkTraceId
    | LinkSpanId
    | Parent => TString
    // Always strings, but checked like attributes: `instrumentation:name + 1`
    // is a valid query that matches nothing
    InstrumentationName | InstrumentationVersion => Dynamic
  }
}

///|
pub fn type_of_attr(attr : @ast.AttributeRef) -> StaticType {
  match attr {
    IntrinsicRef(i) | ParentIntrinsic(i, _) => type_of_intrinsic(i)
    ScopedAttr(_, _) | ParentScopedAttr(_, _) | ParentAttr(_) => Dynamic
  }
}

///|
/// Type of an expression. Arithmetic takes the type of its left operand unless
/// that is dynamic, in which case the right operand decides.
pub fn type_of_expr(expr : @ast.FieldExpr) -> StaticType {
  match expr {
    Empty => TBool
    Literal(v) => type_of_value(v)
    Attr(a) => type_of_attr(a)
    Unary(Not, inner) =>
      match type_of_expr(inner) {
        Dynamic => Dynamic
        _ => TBool
      }
    Unary(Neg, inner) => type_of_expr(inner)
    Binary(Add | Sub | Mul | Div | Mod | Pow, lhs, rhs) =>
      match type_of_expr(lhs) {
        Dynamic => type_of_expr(rhs)
        t => t
      }
    Binary(_, _, _) => TBool
  }
}

///|
/// Whether `op` accepts operands of these static types. Dynamic operands are
/// accepted wherever some runtime type would be.
pub fn operator_accepts(
  op : @ast.BinaryOp,
  a : StaticType,
  b : StaticType,
) -> Bool {
  match op {
    And | Or => a.is_boolean() && b.is_boolean()
    Add | Sub | Mul | Div | Mod | Pow => a.is_numeric() && b.is_numeric()
    RegexEq | NotRegexEq => a.is_textual() && b.is_textual()
    Lt | LtEq | Gt | GtEq =>
      (a.is_numeric() && b.is_numeric()) || (a.is_textual() && b.is_textual())
    Eq | NotEq =>
      a == TNil ||
      b == TNil ||
      a == Dynamic ||
      b == Dynamic ||
      a == b ||
      (a.is_numeric() && b.is_numeric())
  }
}
