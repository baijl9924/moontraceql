///|
/// Operand categories that decide whether two values may meet in an operator.
#derive(Eq)
priv enum ValueClass {
  Numeric
  Text
  Boolean
  StatusCode
  SpanKindCode
  Missing
}

///|
fn class_of(v : @model.AttrValue) -> ValueClass {
  match v {
    Int(_) | Float(_) | Duration(_) => Numeric
    Str(_) => Text
    Bool(_) => Boolean
    Status(_) => StatusCode
    Kind(_) => SpanKindCode
    Array(items) =>
      if items.length() == 0 {
        Missing
      } else {
        class_of(items[0])
      }
    KvList(_) | Bytes(_) | Nil => Missing
  }
}

///|
/// Lexicographic order by Unicode code point, which equals UTF-8 byte order.
/// (`String::compare` orders by length first.)
pub fn compare_text(a : String, b : String) -> Int32 {
  let x = a.to_array()
  let y = b.to_array()
  let shared = if x.length() < y.length() { x.length() } else { y.length() }
  for i = 0; i < shared; i = i + 1 {
    if x[i] != y[i] {
      return if x[i] < y[i] { -1 } else { 1 }
    }
  }
  x.length().compare(y.length())
}

///|
fn ordering_holds(op : @ast.BinaryOp, cmp : Int32) -> Bool {
  match op {
    Eq => cmp == 0
    NotEq => cmp != 0
    Lt => cmp < 0
    LtEq => cmp <= 0
    Gt => cmp > 0
    GtEq => cmp >= 0
    _ => false
  }
}

///|
fn compare_doubles(op : @ast.BinaryOp, x : Double, y : Double) -> Bool {
  match op {
    Eq => x == y
    NotEq => x != y
    Lt => x < y
    LtEq => x <= y
    Gt => x > y
    GtEq => x >= y
    _ => false
  }
}

///|
fn compare_numeric(
  op : @ast.BinaryOp,
  a : @model.AttrValue,
  b : @model.AttrValue,
) -> Bool {
  match (a, b) {
    (Int(x) | Duration(x), Int(y) | Duration(y)) =>
      ordering_holds(op, x.compare(y))
    _ =>
      match (a.as_number(), b.as_number()) {
        (Some(x), Some(y)) => compare_doubles(op, x, y)
        _ => false
      }
  }
}

///|
/// Compiled patterns, shared by all spans of one query.
pub(all) struct RegexCache {
  priv patterns : Map[String, @regex.Regex]
}

///|
pub fn RegexCache::new() -> RegexCache {
  { patterns: Map([]), }
}

///|
/// Matches `text` against `pattern` as a whole (`^(?:pattern)$`).
pub fn RegexCache::matches(
  self : RegexCache,
  text : String,
  pattern : String,
) -> Bool raise SemanticError {
  let compiled = match self.patterns.get(pattern) {
    Some(re) => re
    None => {
      let re = @regex.Regex::compile(pattern, dot_matches_newline=true) catch {
        err => raise InvalidPattern(Show::to_string(err))
      }
      self.patterns[pattern] = re
      re
    }
  }
  compiled.is_full_match(text)
}

///|
/// Compares two scalars of the same class. An array matches when any of its
/// elements does, on either side of the operator.
pub fn compare_values(
  op : @ast.BinaryOp,
  a : @model.AttrValue,
  b : @model.AttrValue,
  cache : RegexCache,
) -> Bool raise SemanticError {
  match (a, b) {
    (Array(items), _) => {
      for i = 0; i < items.length(); i = i + 1 {
        if compare_values(op, items[i], b, cache) {
          return true
        }
      }
      false
    }
    (_, Array(items)) => {
      for i = 0; i < items.length(); i = i + 1 {
        if compare_values(op, a, items[i], cache) {
          return true
        }
      }
      false
    }
    (Str(x), Str(y)) =>
      match op {
        RegexEq => cache.matches(x, y)
        NotRegexEq => !cache.matches(x, y)
        _ => ordering_holds(op, compare_text(x, y))
      }
    (Int(_) | Float(_) | Duration(_), Int(_) | Float(_) | Duration(_)) =>
      compare_numeric(op, a, b)
    (Bool(x), Bool(y)) =>
      match op {
        Eq => x == y
        NotEq => x != y
        _ => false
      }
    (Status(x), Status(y)) =>
      match op {
        Eq => x == y
        NotEq => x != y
        _ => false
      }
    (Kind(x), Kind(y)) =>
      match op {
        Eq => x == y
        NotEq => x != y
        _ => false
      }
    _ => false
  }
}

///|
/// Integer power by repeated squaring, wrapping on overflow. Exponents below
/// one give 1.
fn int_pow(base : Int64, exponent : Int64) -> Int64 {
  let mut result = 1L
  let mut factor = base
  let mut left = exponent
  while left > 0L {
    if left % 2L == 1L {
      result = result * factor
    }
    factor = factor * factor
    left = left / 2L
  }
  result
}

///|
fn int_arithmetic(
  op : @ast.BinaryOp,
  x : Int64,
  y : Int64,
  dialect : Dialect,
) -> @model.AttrValue raise SemanticError {
  match op {
    Add => Int(x + y)
    Sub => Int(x - y)
    Mul => Int(x * y)
    Div => if y == 0L { raise DivisionByZero } else { Int(x / y) }
    Mod => if y == 0L { raise DivisionByZero } else { Int(x % y) }
    Pow =>
      match dialect {
        // v2.9.5 swaps the operands of an integer power: `2 ^ 3` is 9
        Tempo295 => Int(int_pow(y, x))
        Extended =>
          if y < 0L {
            Float(@math.pow(x.to_double(), y.to_double()))
          } else {
            Int(int_pow(x, y))
          }
      }
    _ => Bool(false)
  }
}

///|
fn float_arithmetic(
  op : @ast.BinaryOp,
  x : Double,
  y : Double,
) -> @model.AttrValue {
  match op {
    Add => Float(x + y)
    Sub => Float(x - y)
    Mul => Float(x * y)
    Div => Float(x / y)
    Mod => Float(x % y)
    Pow => Float(@math.pow(x, y))
    _ => Bool(false)
  }
}

///|
/// Applies a binary operator to two evaluated operands.
///
/// Operands of different classes, a missing operand, or an operator that the
/// class does not define all give `false` rather than a missing value. That is
/// why `{ .a + 1 != nil }` holds on spans without `.a`.
pub fn apply_binary(
  op : @ast.BinaryOp,
  a : @model.AttrValue,
  b : @model.AttrValue,
  dialect : Dialect,
  cache : RegexCache,
) -> @model.AttrValue raise SemanticError {
  let class = class_of(a)
  if class == Missing || class != class_of(b) {
    return Bool(false)
  }
  match op {
    And =>
      match (a, b) {
        (Bool(x), Bool(y)) => Bool(x && y)
        _ => Bool(false)
      }
    Or =>
      match (a, b) {
        (Bool(x), Bool(y)) => Bool(x || y)
        _ => Bool(false)
      }
    Eq | NotEq | Lt | LtEq | Gt | GtEq | RegexEq | NotRegexEq =>
      Bool(compare_values(op, a, b, cache))
    Add | Sub | Mul | Div | Mod | Pow =>
      match (a, b) {
        (Array(_), _) | (_, Array(_)) =>
          if class == Numeric {
            raise UnsupportedOperand(
              "arithmetic is not defined for array attributes",
            )
          } else {
            Bool(false)
          }
        (Int(x), Int(y)) => int_arithmetic(op, x, y, dialect)
        _ =>
          match (a.as_number(), b.as_number()) {
            (Some(x), Some(y)) => float_arithmetic(op, x, y)
            _ => Bool(false)
          }
      }
  }
}

///|
/// Applies `!` or unary `-`. Unlike binary operators, a missing or wrongly
/// typed operand fails the query, as it does in Tempo.
pub fn apply_unary(
  op : @ast.UnaryOp,
  v : @model.AttrValue,
  describe : () -> String,
) -> @model.AttrValue raise SemanticError {
  match (op, v) {
    (Not, Bool(b)) => Bool(!b)
    (Neg, Int(i)) => Int(-i)
    (Neg, Float(f)) => Float(-f)
    (Neg, Duration(ns)) => Duration(-ns)
    _ => {
      let expected = match op {
        Not => "a boolean"
        Neg => "a number"
      }
      raise UnsupportedOperand(
        "expression `\{describe()}` expected \{expected}, but got \{type_name(v)}",
      )
    }
  }
}

///|
/// Name of a value's type for error messages.
pub fn type_name(v : @model.AttrValue) -> String {
  match v {
    Str(_) => "string"
    Int(_) => "int"
    Float(_) => "float"
    Bool(_) => "bool"
    Duration(_) => "duration"
    Status(_) => "status"
    Kind(_) => "kind"
    Array(_) => "array"
    KvList(_) => "kvlist"
    Bytes(_) => "bytes"
    Nil => "nil"
  }
}
