///|
/// Byte/character offset span within a TraceQL query string (1-based line & col).
#derive(Eq, Debug)
pub(all) struct SourceSpan {
  start : Int32
  end : Int32
  line : Int32
  col : Int32
}

///|
pub fn SourceSpan::new(
  start : Int32,
  end : Int32,
  line : Int32,
  col : Int32,
) -> SourceSpan {
  { start, end, line, col, }
}

///|
/// TraceQL lexical token kinds.
#derive(Eq, Debug)
pub(all) enum TokenKind {
  // Delimiters
  LBrace // {
  RBrace // }
  LParen // (
  RParen // )
  Comma // ,
  Dot // .
  Pipe // |
  // Literals
  Ident(String)
  AttrName(String) // attribute name after a scope dot, already unquoted
  StringLit(String)
  IntLit(Int64)
  FloatLit(Double)
  DurationLit(Int64) // nanoseconds
  BoolLit(Bool)
  NilLit
  // Logical & comparison operators
  And // &&
  Or // ||
  Bang // !
  Eq // =
  NotEq // !=
  RegexEq // =~
  BangTilde // !~ (not-regex inside {}, not-sibling outside {})
  Lt // <
  LtEq // <=
  Gt // >
  GtEq // >=
  // Structural operators
  ShiftRight // >> (descendant)
  ShiftLeft // << (ancestor)
  Tilde // ~ (sibling)
  BangGt // !> (not child)
  BangLt // !< (not parent)
  BangShiftRight // !>> (not descendant)
  BangShiftLeft // !<< (not ancestor)
  AmpGt // &> (union child)
  AmpLt // &< (union parent)
  AmpShiftRight // &>> (union descendant)
  AmpShiftLeft // &<< (union ancestor)
  AmpTilde // &~ (union sibling)
  // Arithmetic operators
  Plus // +
  Minus // -
  Star // *
  Slash // /
  Percent // %
  Caret // ^
  // End of input
  Eof
}

///|
/// A lexical token paired with its exact source location.
#derive(Eq, Debug)
pub(all) struct Token {
  kind : TokenKind
  span : SourceSpan
}

///|
/// Errors raised while tokenizing a TraceQL query.
#derive(Eq, Debug)
pub(all) suberror LexError {
  UnexpectedChar(Char, SourceSpan)
  UnterminatedString(SourceSpan)
  UnterminatedComment(SourceSpan)
  InvalidNumber(String, SourceSpan)
  InvalidDuration(String, SourceSpan)
  InvalidEscape(Char, SourceSpan)
}

///|
pub impl Show for LexError with fn output(self, logger) {
  match self {
    UnexpectedChar(c, sp) =>
      logger.write_string(
        "Unexpected character '\{c}' at line \{sp.line}, column \{sp.col}",
      )
    UnterminatedString(sp) =>
      logger.write_string(
        "Unterminated string literal starting at line \{sp.line}, column \{sp.col}",
      )
    UnterminatedComment(sp) =>
      logger.write_string(
        "Unterminated block comment starting at line \{sp.line}, column \{sp.col}",
      )
    InvalidNumber(raw, sp) =>
      logger.write_string(
        "Invalid numeric literal '\{raw}' at line \{sp.line}, column \{sp.col}",
      )
    InvalidDuration(raw, sp) =>
      logger.write_string(
        "Invalid duration literal '\{raw}' at line \{sp.line}, column \{sp.col}",
      )
    InvalidEscape(c, sp) =>
      logger.write_string(
        "Invalid escape sequence '\\\{c}' at line \{sp.line}, column \{sp.col}",
      )
  }
}

///|
/// Formats a source diagnostic snippet with caret underline.
pub fn format_diagnostic(
  source : String,
  span : SourceSpan,
  message : String,
) -> String {
  let lines = source.split("\n").collect()
  let line_idx = span.line - 1
  let buf = StringBuilder()
  buf.write_string("error[line \{span.line}, col \{span.col}]: \{message}\n")
  if line_idx >= 0 && line_idx < lines.length() {
    let line_str = lines[line_idx].to_owned()
    let line_num = span.line.to_string()
    buf.write_string(" \{line_num} | \{line_str}\n")
    buf.write_string(" ")
    for _i = 0; _i < line_num.length(); _i = _i + 1 {
      buf.write_char(' ')
    }
    buf.write_string(" | ")
    let pad = if span.col > 1 { span.col - 1 } else { 0 }
    for _i = 0; _i < pad; _i = _i + 1 {
      buf.write_char(' ')
    }
    let width = if span.end > span.start { span.end - span.start } else { 1 }
    buf.write_char('^')
    for _i = 1; _i < width; _i = _i + 1 {
      buf.write_char('~')
    }
  }
  buf.to_string()
}
