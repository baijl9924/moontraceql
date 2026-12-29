///|
priv struct Lexer {
  chars : Array[Char]
  mut pos : Int32
  mut line : Int32
  mut col : Int32
}

///|
fn Lexer::new(input : String) -> Lexer {
  { chars: input.to_array(), pos: 0, line: 1, col: 1, }
}

///|
fn Lexer::peek(self : Lexer) -> Char? {
  if self.pos < self.chars.length() {
    Some(self.chars[self.pos])
  } else {
    None
  }
}

///|
fn Lexer::peek_at(self : Lexer, offset : Int32) -> Char? {
  let idx = self.pos + offset
  if idx >= 0 && idx < self.chars.length() {
    Some(self.chars[idx])
  } else {
    None
  }
}

///|
fn Lexer::advance(self : Lexer) -> Char? {
  if self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    self.pos = self.pos + 1
    if c == '\n' {
      self.line = self.line + 1
      self.col = 1
    } else {
      self.col = self.col + 1
    }
    Some(c)
  } else {
    None
  }
}

///|
fn is_ident_start(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

///|
fn is_ident_continue(c : Char) -> Bool {
  is_ident_start(c) || (c >= '0' && c <= '9') || c == ':'
}

///|
fn is_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_hex_digit(c : Char) -> Bool {
  (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
fn is_duration_unit_start(c : Char) -> Bool {
  c == 'n' ||
  c == 'u' ||
  c == 'µ' ||
  c == 'm' ||
  c == 's' ||
  c == 'h' ||
  c == 'd' ||
  c == 'w' ||
  c == 'y'
}

///|
fn Lexer::skip_ws_and_comments(self : Lexer) -> Unit raise LexError {
  while true {
    match self.peek() {
      Some(' ') | Some('\t') | Some('\r') | Some('\n') => ignore(self.advance())
      Some('/') =>
        match self.peek_at(1) {
          Some('/') => {
            ignore(self.advance())
            ignore(self.advance())
            while true {
              match self.peek() {
                None | Some('\n') => break
                _ => ignore(self.advance())
              }
            }
          }
          Some('*') => {
            let start = self.pos
            let line = self.line
            let col = self.col
            ignore(self.advance())
            ignore(self.advance())
            let mut closed = false
            while true {
              match self.advance() {
                None => break
                Some('*') if self.peek() == Some('/') => {
                  ignore(self.advance())
                  closed = true
                  break
                }
                _ => ()
              }
            }
            if !closed {
              raise UnterminatedComment(
                SourceSpan::new(start, self.pos, line, col),
              )
            }
          }
          _ => break
        }
      _ => break
    }
  }
}

///|
fn Lexer::read_quoted_string(self : Lexer) -> Token raise LexError {
  let start = self.pos
  let line = self.line
  let col = self.col
  ignore(self.advance()) // opening '"'
  let buf = StringBuilder()
  while true {
    match self.advance() {
      None =>
        raise UnterminatedString(SourceSpan::new(start, self.pos, line, col))
      Some('"') =>
        return {
          kind: StringLit(buf.to_string()),
          span: SourceSpan::new(start, self.pos, line, col),
        }
      Some('\\') => {
        let esc_start = self.pos - 1
        let esc_line = self.line
        let esc_col = self.col - 1
        match self.advance() {
          None =>
            raise UnterminatedString(
              SourceSpan::new(start, self.pos, line, col),
            )
          Some('"') => buf.write_char('"')
          Some('\\') => buf.write_char('\\')
          Some('n') => buf.write_char('\n')
          Some('r') => buf.write_char('\r')
          Some('t') => buf.write_char('\t')
          Some('0') => buf.write_char('\u0000')
          Some(other) =>
            raise InvalidEscape(
              other,
              SourceSpan::new(esc_start, self.pos, esc_line, esc_col),
            )
        }
      }
      Some(c) => buf.write_char(c)
    }
  }
  raise UnterminatedString(SourceSpan::new(start, self.pos, line, col))
}

///|
fn Lexer::read_raw_string(self : Lexer) -> Token raise LexError {
  let start = self.pos
  let line = self.line
  let col = self.col
  ignore(self.advance()) // opening '`'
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
      Some(c) => buf.write_char(c)
    }
  }
  raise UnterminatedString(SourceSpan::new(start, self.pos, line, col))
}

///|
fn Lexer::read_unit(self : Lexer) -> (String, Double)? {
  match self.peek() {
    Some('n') if self.peek_at(1) == Some('s') => {
      ignore(self.advance())
      ignore(self.advance())
      Some(("ns", 1.0))
    }
    Some('u') if self.peek_at(1) == Some('s') => {
      ignore(self.advance())
      ignore(self.advance())
      Some(("us", 1_000.0))
    }
    Some('µ') if self.peek_at(1) == Some('s') => {
      ignore(self.advance())
      ignore(self.advance())
      Some(("µs", 1_000.0))
    }
    Some('m') if self.peek_at(1) == Some('s') => {
      ignore(self.advance())
      ignore(self.advance())
      Some(("ms", 1_000_000.0))
    }
    Some('s') => {
      ignore(self.advance())
      Some(("s", 1_000_000_000.0))
    }
    Some('m') => {
      ignore(self.advance())
      Some(("m", 60_000_000_000.0))
    }
    Some('h') => {
      ignore(self.advance())
      Some(("h", 3_600_000_000_000.0))
    }
    Some('d') => {
      ignore(self.advance())
      Some(("d", 86_400_000_000_000.0))
    }
    Some('w') => {
      ignore(self.advance())
      Some(("w", 604_800_000_000_000.0))
    }
    Some('y') => {
      ignore(self.advance())
      Some(("y", 31_536_000_000_000_000.0))
    }
    _ => None
  }
}

///|
fn Lexer::read_number_segment(self : Lexer) -> (String, Bool) {
  let buf = StringBuilder()
  let mut is_float = false
  let mut int_digits = 0
  while true {
    match self.peek() {
      Some(c) if is_digit(c) => {
        int_digits = int_digits + 1
        buf.write_char(c)
        ignore(self.advance())
      }
      _ => break
    }
  }
  if self.peek() == Some('.') {
    is_float = true
    if int_digits == 0 {
      buf.write_char('0')
    }
    buf.write_char('.')
    ignore(self.advance())
    let mut frac_digits = 0
    while true {
      match self.peek() {
        Some(d) if is_digit(d) => {
          frac_digits = frac_digits + 1
          buf.write_char(d)
          ignore(self.advance())
        }
        _ => break
      }
    }
    if frac_digits == 0 {
      buf.write_char('0')
    }
  }
  (buf.to_string(), is_float)
}

///|
fn Lexer::read_number_or_duration(self : Lexer) -> Token raise LexError {
  let start = self.pos
  let line = self.line
  let col = self.col

  // Hex integer literal: 0x... / 0X...
  if self.peek() == Some('0') &&
    (self.peek_at(1) == Some('x') || self.peek_at(1) == Some('X')) {
    ignore(self.advance())
    ignore(self.advance())
    let hex_buf = StringBuilder()
    while true {
      match self.peek() {
        Some(c) if is_hex_digit(c) => {
          hex_buf.write_char(c)
          ignore(self.advance())
        }
        _ => break
      }
    }
    let hex_str = hex_buf.to_string()
    if hex_str.is_empty() {
      raise InvalidNumber("0x", SourceSpan::new(start, self.pos, line, col))
    }
    let val = @string.parse_int64(hex_str, radix=16) catch {
      _ =>
        raise InvalidNumber(
          "0x\{hex_str}",
          SourceSpan::new(start, self.pos, line, col),
        )
    }
    return {
      kind: IntLit(val),
      span: SourceSpan::new(start, self.pos, line, col),
    }
  }

  let (first_num, first_is_float) = self.read_number_segment()

  // Check if followed by a duration unit (e.g., 250ms, 1.5s, 1m30s)
  match self.peek() {
    Some(c) if is_duration_unit_start(c) => {
      let mut total_ns = 0.0
      let mut cur_num = first_num
      let raw_buf = StringBuilder()
      raw_buf.write_string(first_num)
      while true {
        match self.read_unit() {
          Some((unit_str, mult)) => {
            raw_buf.write_string(unit_str)
            let v = @string.parse_double(cur_num) catch {
              _ =>
                raise InvalidDuration(
                  raw_buf.to_string(),
                  SourceSpan::new(start, self.pos, line, col),
                )
            }
            total_ns = total_ns + v * mult
          }
          None =>
            raise InvalidDuration(
              raw_buf.to_string(),
              SourceSpan::new(start, self.pos, line, col),
            )
        }
        // Check for compound duration suffix like `1m30s`
        match self.peek() {
          Some(d) if is_digit(d) => {
            let (next_num, _) = self.read_number_segment()
            raw_buf.write_string(next_num)
            cur_num = next_num
          }
          _ => break
        }
      }
      return {
        kind: DurationLit(total_ns.round().to_int64()),
        span: SourceSpan::new(start, self.pos, line, col),
      }
    }
    _ => ()
  }

  // Scientific notation exponent for float (e.g., 1e5, 2.5e-3)
  let mut is_float = first_is_float
  let num_buf = StringBuilder()
  num_buf.write_string(first_num)
  if self.peek() == Some('e') || self.peek() == Some('E') {
    is_float = true
    num_buf.write_char(self.advance().unwrap())
    if self.peek() == Some('+') || self.peek() == Some('-') {
      num_buf.write_char(self.advance().unwrap())
    }
    let mut exp_digits = 0
    while true {
      match self.peek() {
        Some(c) if is_digit(c) => {
          exp_digits = exp_digits + 1
          num_buf.write_char(c)
          ignore(self.advance())
        }
        _ => break
      }
    }
    if exp_digits == 0 {
      raise InvalidNumber(
        num_buf.to_string(),
        SourceSpan::new(start, self.pos, line, col),
      )
    }
  }
  let raw = num_buf.to_string()
  let span = SourceSpan::new(start, self.pos, line, col)
  if is_float {
    let f = @string.parse_double(raw) catch {
      _ => raise InvalidNumber(raw, span)
    }
    { kind: FloatLit(f), span, }
  } else {
    let i = @string.parse_int64(raw) catch {
      _ => raise InvalidNumber(raw, span)
    }
    { kind: IntLit(i), span, }
  }
}

///|
fn Lexer::read_ident(self : Lexer) -> Token {
  let start = self.pos
  let line = self.line
  let col = self.col
  let buf = StringBuilder()
  while true {
    match self.peek() {
      Some(c) if is_ident_continue(c) => {
        buf.write_char(c)
        ignore(self.advance())
      }
      _ => break
    }
  }
  let word = buf.to_string()
  let span = SourceSpan::new(start, self.pos, line, col)
  let kind = match word {
    "true" => BoolLit(true)
    "false" => BoolLit(false)
    "nil" => NilLit
    _ => Ident(word)
  }
  { kind, span, }
}

///|
/// Tokenizes a TraceQL v2 query string into a token stream terminated by `Eof`.
pub fn tokenize(input : String) -> Array[Token] raise LexError {
  let lex = Lexer::new(input)
  let tokens : Array[Token] = []
  while true {
    lex.skip_ws_and_comments()
    let start = lex.pos
    let line = lex.line
    let col = lex.col
    match lex.peek() {
      None => {
        tokens.push({
          kind: Eof,
          span: SourceSpan::new(start, start, line, col),
        })
        break
      }
      Some('{') => {
        ignore(lex.advance())
        tokens.push({
          kind: LBrace,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some('}') => {
        ignore(lex.advance())
        tokens.push({
          kind: RBrace,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some('(') => {
        ignore(lex.advance())
        tokens.push({
          kind: LParen,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some(')') => {
        ignore(lex.advance())
        tokens.push({
          kind: RParen,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some(',') => {
        ignore(lex.advance())
        tokens.push({
          kind: Comma,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some('.') =>
        match lex.peek_at(1) {
          Some(d) if is_digit(d) => tokens.push(lex.read_number_or_duration())
          _ => {
            ignore(lex.advance())
            tokens.push({
              kind: Dot,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
          }
        }
      Some('+') => {
        ignore(lex.advance())
        tokens.push({
          kind: Plus,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some('-') => {
        ignore(lex.advance())
        tokens.push({
          kind: Minus,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some('*') => {
        ignore(lex.advance())
        tokens.push({
          kind: Star,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some('/') => {
        ignore(lex.advance())
        tokens.push({
          kind: Slash,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some('%') => {
        ignore(lex.advance())
        tokens.push({
          kind: Percent,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some('^') => {
        ignore(lex.advance())
        tokens.push({
          kind: Caret,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some('~') => {
        ignore(lex.advance())
        tokens.push({
          kind: Tilde,
          span: SourceSpan::new(start, lex.pos, line, col),
        })
      }
      Some('&') => {
        ignore(lex.advance())
        match lex.peek() {
          Some('&') => {
            ignore(lex.advance())
            tokens.push({
              kind: And,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
          }
          Some('>') => {
            ignore(lex.advance())
            if lex.peek() == Some('>') {
              ignore(lex.advance())
              tokens.push({
                kind: AmpShiftRight,
                span: SourceSpan::new(start, lex.pos, line, col),
              })
            } else {
              tokens.push({
                kind: AmpGt,
                span: SourceSpan::new(start, lex.pos, line, col),
              })
            }
          }
          Some('<') => {
            ignore(lex.advance())
            if lex.peek() == Some('<') {
              ignore(lex.advance())
              tokens.push({
                kind: AmpShiftLeft,
                span: SourceSpan::new(start, lex.pos, line, col),
              })
            } else {
              tokens.push({
                kind: AmpLt,
                span: SourceSpan::new(start, lex.pos, line, col),
              })
            }
          }
          Some('~') => {
            ignore(lex.advance())
            tokens.push({
              kind: AmpTilde,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
          }
          _ =>
            raise UnexpectedChar(
              '&',
              SourceSpan::new(start, lex.pos, line, col),
            )
        }
      }
      Some('|') => {
        ignore(lex.advance())
        if lex.peek() == Some('|') {
          ignore(lex.advance())
          tokens.push({
            kind: Or,
            span: SourceSpan::new(start, lex.pos, line, col),
          })
        } else {
          tokens.push({
            kind: Pipe,
            span: SourceSpan::new(start, lex.pos, line, col),
          })
        }
      }
      Some('=') => {
        ignore(lex.advance())
        if lex.peek() == Some('~') {
          ignore(lex.advance())
          tokens.push({
            kind: RegexEq,
            span: SourceSpan::new(start, lex.pos, line, col),
          })
        } else {
          tokens.push({
            kind: Eq,
            span: SourceSpan::new(start, lex.pos, line, col),
          })
        }
      }
      Some('!') => {
        ignore(lex.advance())
        match lex.peek() {
          Some('=') => {
            ignore(lex.advance())
            tokens.push({
              kind: NotEq,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
          }
          Some('~') => {
            ignore(lex.advance())
            tokens.push({
              kind: BangTilde,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
          }
          Some('>') => {
            ignore(lex.advance())
            if lex.peek() == Some('>') {
              ignore(lex.advance())
              tokens.push({
                kind: BangShiftRight,
                span: SourceSpan::new(start, lex.pos, line, col),
              })
            } else {
              tokens.push({
                kind: BangGt,
                span: SourceSpan::new(start, lex.pos, line, col),
              })
            }
          }
          Some('<') => {
            ignore(lex.advance())
            if lex.peek() == Some('<') {
              ignore(lex.advance())
              tokens.push({
                kind: BangShiftLeft,
                span: SourceSpan::new(start, lex.pos, line, col),
              })
            } else {
              tokens.push({
                kind: BangLt,
                span: SourceSpan::new(start, lex.pos, line, col),
              })
            }
          }
          _ =>
            tokens.push({
              kind: Bang,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
        }
      }
      Some('>') => {
        ignore(lex.advance())
        match lex.peek() {
          Some('>') => {
            ignore(lex.advance())
            tokens.push({
              kind: ShiftRight,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
          }
          Some('=') => {
            ignore(lex.advance())
            tokens.push({
              kind: GtEq,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
          }
          _ =>
            tokens.push({
              kind: Gt,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
        }
      }
      Some('<') => {
        ignore(lex.advance())
        match lex.peek() {
          Some('<') => {
            ignore(lex.advance())
            tokens.push({
              kind: ShiftLeft,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
          }
          Some('=') => {
            ignore(lex.advance())
            tokens.push({
              kind: LtEq,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
          }
          _ =>
            tokens.push({
              kind: Lt,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
        }
      }
      Some('"') => tokens.push(lex.read_quoted_string())
      Some('`') => tokens.push(lex.read_raw_string())
      Some(c) if is_digit(c) => tokens.push(lex.read_number_or_duration())
      Some(c) if is_ident_start(c) => tokens.push(lex.read_ident())
      Some(c) => {
        ignore(lex.advance())
        raise UnexpectedChar(c, SourceSpan::new(start, lex.pos, line, col))
      }
    }
  }
  tokens
}
