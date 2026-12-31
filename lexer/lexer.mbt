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
fn is_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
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
fn is_ident_continue(c : Char) -> Bool {
  is_ident_start(c) || is_digit(c)
}

///|
/// Reads `[A-Za-z_][A-Za-z0-9_]*` without consuming anything else.
fn Lexer::read_word(self : Lexer) -> String {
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
  buf.to_string()
}

///|
/// Scopes whose members are written with a colon, as in `span:duration`.
fn is_colon_scope(word : String) -> Bool {
  match word {
    "span" | "trace" | "event" | "link" | "instrumentation" => true
    _ => false
  }
}

///|
/// Reads a keyword or identifier. Colon-scoped intrinsics are returned as one
/// identifier (`span:duration`), and whitespace after the colon is allowed.
fn Lexer::read_ident(self : Lexer) -> Token raise LexError {
  let start = self.pos
  let line = self.line
  let col = self.col
  let mut word = self.read_word()
  if is_colon_scope(word) && self.peek() == Some(':') {
    ignore(self.advance())
    self.skip_ws_and_comments()
    match self.peek() {
      Some(c) if is_ident_start(c) => word = "\{word}:\{self.read_word()}"
      _ =>
        raise UnexpectedChar(':', SourceSpan::new(start, self.pos, line, col))
    }
  }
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
/// Characters that end an attribute name. Everything else, including `-`, `+`,
/// `/`, `:` and non-ASCII letters, belongs to the name.
pub fn is_attr_terminator(c : Char) -> Bool {
  match c {
    '{'
    | '}'
    | '('
    | ')'
    | '='
    | '~'
    | '!'
    | '<'
    | '>'
    | '&'
    | '|'
    | '^'
    | ','
    | ' '
    | '\t'
    | '\r'
    | '\n' => true
    _ => false
  }
}

///|
/// Reads the attribute name that follows a scope dot. Names may contain quoted
/// sections (`span."foo bar".baz`) in which only `\"` and `\\` are escapes.
fn Lexer::read_attr_name(self : Lexer) -> Token raise LexError {
  let start = self.pos
  let line = self.line
  let col = self.col
  let buf = StringBuilder()
  let mut quoted = false
  while true {
    match self.peek() {
      None => break
      Some('"') => {
        quoted = true
        ignore(self.advance())
        self.read_attr_quoted_section(buf)
      }
      Some(c) if is_attr_terminator(c) => break
      Some(c) => {
        buf.write_char(c)
        ignore(self.advance())
      }
    }
  }
  let name = buf.to_string()
  if name.is_empty() && !quoted {
    let c = self.peek().unwrap_or('.')
    raise UnexpectedChar(c, SourceSpan::new(start, self.pos + 1, line, col))
  }
  { kind: AttrName(name), span: SourceSpan::new(start, self.pos, line, col), }
}

///|
fn Lexer::read_attr_quoted_section(
  self : Lexer,
  buf : StringBuilder,
) -> Unit raise LexError {
  let start = self.pos - 1
  let line = self.line
  let col = self.col - 1
  while true {
    match self.advance() {
      None =>
        raise UnterminatedString(SourceSpan::new(start, self.pos, line, col))
      Some('"') => return
      Some('\\') =>
        match self.advance() {
          Some('"') => buf.write_char('"')
          Some('\\') => buf.write_char('\\')
          Some(c) =>
            raise InvalidEscape(c, SourceSpan::new(start, self.pos, line, col))
          None =>
            raise UnterminatedString(
              SourceSpan::new(start, self.pos, line, col),
            )
        }
      Some(c) => buf.write_char(c)
    }
  }
}

///|
/// True when the input after the current position is `<word>.` or `<word>` for a
/// word that keeps its own meaning after `parent.` (a scope or an intrinsic).
fn Lexer::parent_member_is_keyword(self : Lexer) -> Bool {
  let buf = StringBuilder()
  let mut offset = 0
  while true {
    match self.peek_at(offset) {
      Some(c) if is_ident_continue(c) => {
        buf.write_char(c)
        offset = offset + 1
      }
      _ => break
    }
  }
  let next = self.peek_at(offset)
  match buf.to_string() {
    "span" | "resource" | "event" | "link" | "instrumentation" =>
      next is Some('.' | ':')
    "duration"
    | "name"
    | "status"
    | "statusMessage"
    | "kind"
    | "rootName"
    | "rootServiceName"
    | "traceDuration"
    | "nestedSetLeft"
    | "nestedSetRight"
    | "nestedSetParent"
    | "childCount" =>
      match next {
        None => true
        Some(c) => is_attr_terminator(c)
      }
    _ => false
  }
}

///|
/// True when the token before position `at` is `word`, with nothing in between.
fn is_word_before(tokens : Array[Token], word : String, at : Int32) -> Bool {
  let offset = if tokens.length() > 0 && tokens[tokens.length() - 1].kind == Dot {
    2
  } else {
    1
  }
  let idx = tokens.length() - offset
  idx >= 0 && tokens[idx].kind == Ident(word) && tokens[idx].span.end == at
}

///|
/// `span.5xx` is an attribute, while a free-standing `.5` is a number.
fn after_scope_word(tokens : Array[Token], at : Int32) -> Bool {
  if tokens.length() == 0 {
    return false
  }
  let last = tokens[tokens.length() - 1]
  last.span.end == at &&
  (match last.kind {
    Ident("span" | "resource" | "event" | "link" | "instrumentation" | "parent") =>
      true
    _ => false
  })
}

///|
/// Tokenizes a TraceQL query string into a token stream terminated by `Eof`.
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
          Some(d) if is_digit(d) && !after_scope_word(tokens, start) =>
            tokens.push(lex.read_number_or_duration())
          _ => {
            ignore(lex.advance())
            tokens.push({
              kind: Dot,
              span: SourceSpan::new(start, lex.pos, line, col),
            })
            // `parent.<scope>.` and `parent.<intrinsic>` continue as keywords;
            // `parent..name` reads its own dot on the next turn.
            let after_parent = is_word_before(tokens, "parent", start)
            let keep_going = after_parent &&
              (lex.peek() == Some('.') || lex.parent_member_is_keyword())
            if !keep_going {
              tokens.push(lex.read_attr_name())
            }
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
