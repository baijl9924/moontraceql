///|
/// Which language a query is checked and evaluated against.
#derive(Eq, Debug)
pub(all) enum Dialect {
  /// TraceQL exactly as Grafana Tempo v2.9.5 accepts and answers it. Default.
  Tempo295
  /// Tempo v2.9.5 grammar plus MoonTraceQL conveniences that Tempo rejects:
  /// `parent`, `parent.*`, `childCount` and arithmetic between aggregates.
  /// Predicates run on every loaded span, so `{ !(.a != nil) }` finds spans
  /// without `.a`, and `^` and `avg()` follow ordinary arithmetic.
  Extended
}

///|
pub fn Dialect::to_string(self : Dialect) -> String {
  match self {
    Tempo295 => "tempo-2.9.5"
    Extended => "extended"
  }
}

///|
pub fn Dialect::from_str(raw : String) -> Dialect? {
  match raw.trim().to_owned().to_lower() {
    "" | "tempo" | "tempo-2.9.5" => Some(Tempo295)
    "extended" => Some(Extended)
    _ => None
  }
}

///|
/// Errors that make a whole query fail, as opposed to a span not matching.
#derive(Eq, Debug)
pub(all) suberror SemanticError {
  /// Integer `/` or `%` by zero. Tempo v2.9.5 rejects this in a constant and
  /// crashes when it happens on span data; both are ordinary errors here.
  DivisionByZero
  InvalidPattern(String)
  UnsupportedOperand(String)
}

///|
pub impl Show for SemanticError with fn output(self, logger) {
  match self {
    DivisionByZero => logger.write_string("integer division by zero")
    InvalidPattern(msg) => logger.write_string(msg)
    UnsupportedOperand(msg) => logger.write_string(msg)
  }
}
