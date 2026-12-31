///|
/// Prints an expression the way Tempo names groups and aggregates in its
/// responses: `by((.n + 1) = 3)`, `avg(duration)`. Nested operators are always
/// parenthesized, strings use backticks and attribute names are unquoted, so a
/// label is for display and is not always valid TraceQL.
pub fn expr_label(expr : FieldExpr) -> String {
  match expr {
    Empty => "true"
    Literal(v) => literal_label(v)
    Attr(a) => attr_label(a)
    Unary(op, inner) => {
      let sign = match op {
        Not => "!"
        Neg => "-"
      }
      "\{sign}\{operand_label(inner)}"
    }
    Binary(op, lhs, rhs) =>
      "\{operand_label(lhs)} \{format_binary_op(op)} \{operand_label(rhs)}"
  }
}

///|
fn operand_label(expr : FieldExpr) -> String {
  match expr {
    Unary(_, _) | Binary(_, _, _) => "(\{expr_label(expr)})"
    _ => expr_label(expr)
  }
}

///|
/// Name of an attribute in a response, without quoting.
pub fn attr_label(attr : AttributeRef) -> String {
  match attr {
    ScopedAttr(scope, key) => "\{format_scope_prefix(scope)}\{key}"
    ParentScopedAttr(Unscoped, key) => "parent..\{key}"
    ParentScopedAttr(scope, key) => "parent.\{format_scope_prefix(scope)}\{key}"
    ParentAttr(key) => "parent.\{key}"
    _ => format_attr_ref(attr)
  }
}

///|
fn literal_label(v : @model.AttrValue) -> String {
  match v {
    Str(s) => "`\{s}`"
    Duration(ns) => @model.format_duration_clock(ns)
    Float(f) => float_label(f)
    _ => format_literal(v)
  }
}

///|
/// Shortest decimal form of a number, switching to an exponent below 1e-4 and
/// from 1e6 on: `100000.0`, `1e+06`, `1.5e-05`.
fn float_label(f : Double) -> String {
  if f.is_nan() {
    return "NaN.0"
  }
  if f.is_inf() {
    return if f > 0.0 { "+Inf.0" } else { "-Inf.0" }
  }
  if f == 0.0 {
    return if 1.0 / f < 0.0 { "-0.0" } else { "0.0" }
  }
  let digits = StringBuilder()
  let mut point = 0 // digits before the decimal point, leading zeros dropped
  let mut exponent = 0
  let mut exponent_sign = 1
  let mut seen_point = false
  let mut in_exponent = false
  for c in f.abs().to_string() {
    match c {
      'e' | 'E' => in_exponent = true
      '-' => exponent_sign = -1
      '+' => ()
      '.' => seen_point = true
      _ if in_exponent => exponent = exponent * 10 + (c.to_int() - '0'.to_int())
      '0' if digits.is_empty() => if seen_point { point = point - 1 }
      _ => {
        digits.write_char(c)
        if !seen_point {
          point = point + 1
        }
      }
    }
  }
  let digits = digits.to_string().trim_end(chars="0").to_owned()
  let sign = if f < 0.0 { "-" } else { "" }
  let magnitude = point + exponent_sign * exponent - 1
  if magnitude < -4 || magnitude >= 6 {
    let head = digits[0:1]
    let tail = digits[1:]
    let mantissa = if tail.is_empty() { "\{head}" } else { "\{head}.\{tail}" }
    let size = magnitude.abs()
    let pad = if size < 10 { "0" } else { "" }
    "\{sign}\{mantissa}e\{if magnitude < 0 { "-" } else { "+" }}\{pad}\{size}"
  } else if magnitude < 0 {
    "\{sign}0.\{String::make(-magnitude - 1, '0')}\{digits}"
  } else if digits.length() <= magnitude + 1 {
    "\{sign}\{digits}\{String::make(magnitude + 1 - digits.length(), '0')}.0"
  } else {
    "\{sign}\{digits[0:magnitude + 1]}.\{digits[magnitude + 1:]}"
  }
}

///|
/// Label of an aggregate call, such as `count()` or `avg(.n + 1)`.
pub fn aggregate_label(func : AggregateFunc, expr_opt : FieldExpr?) -> String {
  let name = match func {
    Count => "count"
    Avg => "avg"
    Min => "min"
    Max => "max"
    Sum => "sum"
  }
  match expr_opt {
    Some(e) => "\{name}(\{expr_label(e)})"
    None => "\{name}()"
  }
}
