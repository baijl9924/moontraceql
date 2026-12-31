///|
fn is_hex_digit(c : Char) -> Bool {
  is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
fn hex_value(c : Char) -> Int32 {
  if is_digit(c) {
    c.to_int() - '0'.to_int()
  } else if c >= 'a' && c <= 'f' {
    c.to_int() - 'a'.to_int() + 10
  } else {
    c.to_int() - 'A'.to_int() + 10
  }
}

///|
/// Decodes raw bytes collected from `\xHH` and `\ooo` escapes as UTF-8. Invalid
/// sequences become U+FFFD, one per offending byte.
fn flush_escaped_bytes(bytes : Array[Int32], out : StringBuilder) -> Unit {
  let n = bytes.length()
  let mut i = 0
  while i < n {
    let b0 = bytes[i]
    let (len, min_code, initial) = if b0 < 0x80 {
      (1, 0, b0)
    } else if b0 >= 0xC2 && b0 <= 0xDF {
      (2, 0x80, b0 & 0x1F)
    } else if b0 >= 0xE0 && b0 <= 0xEF {
      (3, 0x800, b0 & 0x0F)
    } else if b0 >= 0xF0 && b0 <= 0xF4 {
      (4, 0x10000, b0 & 0x07)
    } else {
      (0, 0, 0)
    }
    let mut code = initial
    let mut valid = len > 0 && i + len <= n
    if valid {
      for k = 1; k < len; k = k + 1 {
        let b = bytes[i + k]
        if b < 0x80 || b > 0xBF {
          valid = false
          break
        }
        code = (code << 6) | (b & 0x3F)
      }
    }
    if valid && code >= min_code {
      match code.to_char() {
        Some(c) => {
          out.write_char(c)
          i = i + len
          continue
        }
        None => ()
      }
    }
    out.write_char('\u{FFFD}')
    i = i + 1
  }
  bytes.clear()
}

///|
/// Reads a fixed-width numeric escape body in the given radix.
fn Lexer::read_escape_digits(
  self : Lexer,
  count : Int32,
  radix : Int32,
  first : Int32,
) -> Int32? {
  let mut value = first
  for _i = 0; _i < count; _i = _i + 1 {
    match self.peek() {
      Some(c) if is_hex_digit(c) && hex_value(c) < radix => {
        value = value * radix + hex_value(c)
        ignore(self.advance())
      }
      _ => return None
    }
  }
  Some(value)
}

///|
/// Reads a double-quoted string using Go escape rules, which TraceQL inherits:
/// `\a \b \f \n \r \t \v \\ \"`, `\ooo`, `\xHH`, `\uHHHH` and `\UHHHHHHHH`.
/// A raw line break inside the quotes is an error; use backticks for that.
fn Lexer::read_quoted_string(self : Lexer) -> Token raise LexError {
  let start = self.pos
  let line = self.line
  let col = self.col
  ignore(self.advance()) // opening quote
  let buf = StringBuilder()
  let bytes : Array[Int32] = []
  while true {
    match self.advance() {
      None | Some('\n') =>
        raise UnterminatedString(SourceSpan::new(start, self.pos, line, col))
      Some('"') => {
        flush_escaped_bytes(bytes, buf)
        return {
          kind: StringLit(buf.to_string()),
          span: SourceSpan::new(start, self.pos, line, col),
        }
      }
      Some('\\') => {
        let esc_start = self.pos - 1
        let esc_line = self.line
        let esc_col = self.col - 1
        let esc = match self.advance() {
          Some(c) => c
          None =>
            raise UnterminatedString(
              SourceSpan::new(start, self.pos, line, col),
            )
        }
        let simple = match esc {
          'a' => '\u{07}'
          'b' => '\u{08}'
          'f' => '\u{0C}'
          'n' => '\n'
          'r' => '\r'
          't' => '\t'
          'v' => '\u{0B}'
          '\\' => '\\'
          '"' => '"'
          _ => '\u{00}'
        }
        if simple != '\u{00}' {
          flush_escaped_bytes(bytes, buf)
          buf.write_char(simple)
          continue
        }
        let ok = match esc {
          'x' =>
            match self.read_escape_digits(2, 16, 0) {
              Some(b) => {
                bytes.push(b)
                true
              }
              None => false
            }
          '0' | '1' | '2' | '3' | '4' | '5' | '6' | '7' =>
            match self.read_escape_digits(2, 8, hex_value(esc)) {
              Some(b) if b <= 0xFF => {
                bytes.push(b)
                true
              }
              _ => false
            }
          'u' | 'U' =>
            match
              self.read_escape_digits(if esc == 'u' { 4 } else { 8 }, 16, 0) {
              Some(code) if code >= 0 &&
                code <= 0x10FFFF &&
                !(code >= 0xD800 && code <= 0xDFFF) => {
                flush_escaped_bytes(bytes, buf)
                buf.write_char(code.unsafe_to_char())
                true
              }
              _ => false
            }
          _ => false
        }
        if !ok {
          raise InvalidEscape(
            esc,
            SourceSpan::new(esc_start, self.pos, esc_line, esc_col),
          )
        }
      }
      Some(c) => {
        flush_escaped_bytes(bytes, buf)
        buf.write_char(c)
      }
    }
  }
  raise UnterminatedString(SourceSpan::new(start, self.pos, line, col))
}

///|
/// Reads a backtick string: no escapes, line breaks allowed, `\r` dropped.
fn Lexer::read_raw_string(self : Lexer) -> Token raise LexError {
  let start = self.pos
  let line = self.line
  let col = self.col
  ignore(self.advance()) // opening backtick
  let buf = StringBuilder()
  while true {
    match self.advance() {
      None =>
        raise UnterminatedString(SourceSpan::new(start, self.pos, line, col))
      Some('`') =>
        return {
          kind: StringLit(buf.to_string()),
          span: SourceSpan::new(start, self.pos, line, col),
        }
      Some('\r') => ()
      Some(c) => buf.write_char(c)
    }
  }
  raise UnterminatedString(SourceSpan::new(start, self.pos, line, col))
}
