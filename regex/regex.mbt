///|
/// Errors raised while compiling a regular expression pattern.
#derive(Eq, Debug)
pub(all) suberror RegexError {
  InvalidPattern(String, Int32)
}

///|
pub impl Show for RegexError with fn output(self, logger) {
  match self {
    InvalidPattern(msg, pos) =>
      logger.write_string("Invalid regex at offset \{pos}: \{msg}")
  }
}

///|
priv enum CharMatcher {
  AnyChar(Bool) // dot_matches_nl (`(?s)`)
  Single(Char, Bool) // (target, case_insensitive)
  Class(Bool, Array[(Char, Char)], Array[(String, Bool)], Bool)
  // (negated, ranges, unicode_props: (name, negated), case_insensitive)
}

///|
priv enum Node {
  Empty
  Matcher(CharMatcher)
  AnchorStart // \A or non-multiline ^
  AnchorEnd // \z or non-multiline $
  AnchorLineStart // multiline ^
  AnchorLineEnd // multiline $
  WordBoundary // \b
  NonWordBoundary // \B
  Concat(Array[Node])
  Alt(Array[Node])
  Repeat(Node, Int32, Int32?)
}

///|
priv enum Inst {
  Match
  Consume(CharMatcher)
  AssertStart
  AssertEnd
  AssertLineStart
  AssertLineEnd
  AssertWordBoundary
  AssertNonWordBoundary
  Jmp(Int32)
  Split(Int32, Int32)
}

///|
/// Compiled linear-time Thompson NFA regular expression.
/// Uses bounded NFA compilation and generation-stamped state execution (no
/// exponential backtracking). Supports Go/RE2 syntax used by Tempo 2.9.x TraceQL:
/// inline & scoped flags `(?imsU)` / `(?-imsU)` / `(?flags:...)`, named groups
/// `(?P<name>...)`, `\A`/`\z`/`\b`/`\B`, `\Q...\E`, hex escapes `\xHH`/`\x{...}`,
/// POSIX character classes `[[:alpha:]]`, Unicode general categories `\p{...}` /
/// `\P{...}`, and bounded input/nesting limits.
pub struct Regex {
  pattern : String
  priv program : Array[Inst]
  priv has_meta : Bool
}

///|
pub fn Regex::pattern(self : Regex) -> String {
  self.pattern
}

///|
/// Returns true if the pattern contains regex metacharacters (used by the TraceQL linter
/// to detect patterns that can be simplified from `=~` to `=`).
pub fn Regex::has_metacharacters(self : Regex) -> Bool {
  self.has_meta
}

///|
/// Returns the number of compiled Thompson NFA bytecode instructions.
pub fn Regex::instruction_count(self : Regex) -> Int32 {
  self.program.length()
}

///|
const MAX_PATTERN_LEN : Int32 = 4096

///|
const MAX_GROUP_DEPTH : Int32 = 64

///|
priv struct Parser {
  chars : Array[Char]
  mut pos : Int32
  mut case_insensitive : Bool
  mut multiline : Bool
  mut dot_matches_nl : Bool
  mut ungreedy : Bool
  mut has_meta : Bool
  mut group_depth : Int32
}

///|
fn Parser::new(pattern : String, dot_matches_nl : Bool) -> Parser {
  {
    chars: pattern.to_array(),
    pos: 0,
    case_insensitive: false,
    multiline: false,
    dot_matches_nl,
    ungreedy: false,
    has_meta: false,
    group_depth: 0,
  }
}

///|
fn Parser::peek(self : Parser) -> Char? {
  if self.pos < self.chars.length() {
    Some(self.chars[self.pos])
  } else {
    None
  }
}

///|
fn Parser::peek_at(self : Parser, offset : Int32) -> Char? {
  let idx = self.pos + offset
  if idx >= 0 && idx < self.chars.length() {
    Some(self.chars[idx])
  } else {
    None
  }
}

///|
fn Parser::advance(self : Parser) -> Char? {
  if self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    self.pos = self.pos + 1
    Some(c)
  } else {
    None
  }
}

///|
fn Parser::parse_alt(self : Parser) -> Node raise RegexError {
  let branches : Array[Node] = [self.parse_concat()]
  while self.peek() == Some('|') {
    self.has_meta = true
    ignore(self.advance())
    branches.push(self.parse_concat())
  }
  if branches.length() == 1 {
    branches[0]
  } else {
    Alt(branches)
  }
}

///|
fn Parser::parse_concat(self : Parser) -> Node raise RegexError {
  let parts : Array[Node] = []
  while true {
    match self.peek() {
      None | Some('|') | Some(')') => break
      _ => {
        let item = self.parse_quantified()
        match item {
          Empty => ()
          _ => parts.push(item)
        }
      }
    }
  }
  if parts.length() == 0 {
    Empty
  } else if parts.length() == 1 {
    parts[0]
  } else {
    Concat(parts)
  }
}

///|
fn Parser::parse_quantified(self : Parser) -> Node raise RegexError {
  let mut atom = self.parse_atom()
  while true {
    match self.peek() {
      Some('*') => {
        self.has_meta = true
        ignore(self.advance())
        if self.peek() == Some('?') {
          ignore(self.advance())
        }
        atom = Repeat(atom, 0, None)
      }
      Some('+') => {
        self.has_meta = true
        ignore(self.advance())
        if self.peek() == Some('?') {
          ignore(self.advance())
        }
        atom = Repeat(atom, 1, None)
      }
      Some('?') => {
        self.has_meta = true
        ignore(self.advance())
        if self.peek() == Some('?') {
          ignore(self.advance())
        }
        atom = Repeat(atom, 0, Some(1))
      }
      Some('{') => {
        let saved = self.pos
        match self.try_parse_brace_quantifier() {
          Some((min_rep, max_rep)) => {
            self.has_meta = true
            if self.peek() == Some('?') {
              ignore(self.advance())
            }
            atom = match (atom, min_rep, max_rep) {
              (Empty, _, _) | (_, 0, Some(0)) => Empty
              _ => Repeat(atom, min_rep, max_rep)
            }
          }
          None => {
            self.pos = saved
            break
          }
        }
      }
      _ => break
    }
  }
  atom
}

///|
fn Parser::try_parse_brace_quantifier(
  self : Parser,
) -> (Int32, Int32?)? raise RegexError {
  let start = self.pos
  ignore(self.advance()) // '{'
  let mut min_val = 0
  let mut has_min = false
  while true {
    match self.peek() {
      Some(c) if c >= '0' && c <= '9' => {
        has_min = true
        min_val = min_val * 10 + (c.to_int() - '0'.to_int())
        if min_val > 1000 {
          raise InvalidPattern("Quantifier repetition bound too large", start)
        }
        ignore(self.advance())
      }
      _ => break
    }
  }
  if !has_min {
    return None
  }
  match self.peek() {
    Some('}') => {
      ignore(self.advance())
      Some((min_val, Some(min_val)))
    }
    Some(',') => {
      ignore(self.advance())
      if self.peek() == Some('}') {
        ignore(self.advance())
        return Some((min_val, None))
      }
      let mut max_val = 0
      let mut has_max = false
      while true {
        match self.peek() {
          Some(c) if c >= '0' && c <= '9' => {
            has_max = true
            max_val = max_val * 10 + (c.to_int() - '0'.to_int())
            if max_val > 1000 {
              raise InvalidPattern(
                "Quantifier repetition bound too large", start,
              )
            }
            ignore(self.advance())
          }
          _ => break
        }
      }
      if has_max && self.peek() == Some('}') {
        ignore(self.advance())
        if max_val < min_val {
          raise InvalidPattern("Invalid quantifier range: max < min", start)
        }
        Some((min_val, Some(max_val)))
      } else {
        None
      }
    }
    _ => None
  }
}

///|
fn Parser::parse_atom(self : Parser) -> Node raise RegexError {
  let start = self.pos
  match self.advance() {
    None => raise InvalidPattern("Unexpected end of pattern", start)
    Some('.') => {
      self.has_meta = true
      Matcher(AnyChar(self.dot_matches_nl))
    }
    Some('^') => {
      self.has_meta = true
      if self.multiline {
        AnchorLineStart
      } else {
        AnchorStart
      }
    }
    Some('$') => {
      self.has_meta = true
      if self.multiline {
        AnchorLineEnd
      } else {
        AnchorEnd
      }
    }
    Some('(') => {
      self.has_meta = true
      let saved_ci = self.case_insensitive
      let saved_ml = self.multiline
      let saved_dot = self.dot_matches_nl
      let saved_ug = self.ungreedy
      let mut is_inline_flag_only = false
      if self.peek() == Some('?') {
        ignore(self.advance())
        match self.peek() {
          Some(':') => ignore(self.advance())
          Some('P') if self.peek_at(1) == Some('<') => {
            // RE2 named capture group `(?P<name>...)`
            ignore(self.advance()) // 'P'
            ignore(self.advance()) // '<'
            let mut name_len = 0
            while true {
              match self.advance() {
                None =>
                  raise InvalidPattern("Unclosed named capture group", start)
                Some('>') => break
                Some(ch) => {
                  let ok = (ch >= 'a' && ch <= 'z') ||
                    (ch >= 'A' && ch <= 'Z') ||
                    (ch >= '0' && ch <= '9') ||
                    ch == '_'
                  if !ok {
                    raise InvalidPattern(
                      "Invalid character in group name",
                      self.pos - 1,
                    )
                  }
                  name_len = name_len + 1
                }
              }
            }
            if name_len == 0 {
              raise InvalidPattern("Empty named capture group", start)
            }
          }
          _ => {
            // Parse RE2 flag specification: [imsU]*(-[imsU]+)?(:|))
            let mut neg = false
            let mut saw_flag = false
            let mut saw_neg_flag = false
            while true {
              match self.peek() {
                Some('i') => {
                  ignore(self.advance())
                  self.case_insensitive = !neg
                  saw_flag = true
                  if neg {
                    saw_neg_flag = true
                  }
                }
                Some('m') => {
                  ignore(self.advance())
                  self.multiline = !neg
                  saw_flag = true
                  if neg {
                    saw_neg_flag = true
                  }
                }
                Some('s') => {
                  ignore(self.advance())
                  self.dot_matches_nl = !neg
                  saw_flag = true
                  if neg {
                    saw_neg_flag = true
                  }
                }
                Some('U') => {
                  ignore(self.advance())
                  self.ungreedy = !neg
                  saw_flag = true
                  if neg {
                    saw_neg_flag = true
                  }
                }
                Some('-') if !neg => {
                  ignore(self.advance())
                  neg = true
                }
                Some(')') => {
                  if !saw_flag || (neg && !saw_neg_flag) {
                    raise InvalidPattern("Invalid group flag syntax", self.pos)
                  }
                  ignore(self.advance())
                  is_inline_flag_only = true
                  break
                }
                Some(':') => {
                  if !saw_flag || (neg && !saw_neg_flag) {
                    raise InvalidPattern("Invalid group flag syntax", self.pos)
                  }
                  ignore(self.advance())
                  break
                }
                _ =>
                  raise InvalidPattern("Unsupported group modifier", self.pos)
              }
            }
          }
        }
      }
      if is_inline_flag_only {
        // Inline flag `(?i)` / `(?m)` / `(?s)` / `(?U)` applies to remainder of enclosing group.
        return Empty
      }
      if self.group_depth >= MAX_GROUP_DEPTH {
        raise InvalidPattern(
          "Regex group nesting exceeds maximum depth (\{MAX_GROUP_DEPTH})",
          start,
        )
      }
      self.group_depth = self.group_depth + 1
      let inner = self.parse_alt()
      self.group_depth = self.group_depth - 1
      if self.advance() != Some(')') {
        raise InvalidPattern("Unclosed group `(`", start)
      }
      self.case_insensitive = saved_ci
      self.multiline = saved_ml
      self.dot_matches_nl = saved_dot
      self.ungreedy = saved_ug
      inner
    }
    Some('[') => {
      self.has_meta = true
      self.parse_char_class(start)
    }
    Some('\\') => {
      self.has_meta = true
      self.parse_escape(start)
    }
    Some('*') | Some('+') | Some('?') =>
      raise InvalidPattern("Nothing to repeat", start)
    Some(')') => raise InvalidPattern("Unmatched closing `)`", start)
    Some(c) => Matcher(Single(c, self.case_insensitive))
  }
}

///|
fn hex_digit_val(c : Char) -> Int32? {
  if c >= '0' && c <= '9' {
    Some(c.to_int() - '0'.to_int())
  } else if c >= 'a' && c <= 'f' {
    Some(10 + c.to_int() - 'a'.to_int())
  } else if c >= 'A' && c <= 'F' {
    Some(10 + c.to_int() - 'A'.to_int())
  } else {
    None
  }
}

///|
fn Parser::parse_hex_escape(
  self : Parser,
  start : Int32,
) -> Char raise RegexError {
  if self.peek() == Some('{') {
    ignore(self.advance())
    let mut val : Int32 = 0
    let mut count = 0
    while true {
      match self.peek() {
        Some('}') => {
          ignore(self.advance())
          break
        }
        Some(c) =>
          match hex_digit_val(c) {
            Some(d) => {
              ignore(self.advance())
              val = val * 16 + d
              count = count + 1
              if val > 0x10FFFF {
                raise InvalidPattern("Unicode escape out of range", start)
              }
            }
            None =>
              raise InvalidPattern("Invalid hex digit in `\\x{...}`", start)
          }
        None => raise InvalidPattern("Unclosed `\\x{...}` escape", start)
      }
    }
    if count == 0 {
      raise InvalidPattern("Empty `\\x{}` escape", start)
    }
    Int32::unsafe_to_char(val)
  } else {
    let d1 = match self.advance() {
      Some(c) =>
        match hex_digit_val(c) {
          Some(v) => v
          None => raise InvalidPattern("Invalid hex escape `\\xHH`", start)
        }
      None => raise InvalidPattern("Truncated hex escape `\\xHH`", start)
    }
    let d2 = match self.advance() {
      Some(c) =>
        match hex_digit_val(c) {
          Some(v) => v
          None => raise InvalidPattern("Invalid hex escape `\\xHH`", start)
        }
      None => raise InvalidPattern("Truncated hex escape `\\xHH`", start)
    }
    Int32::unsafe_to_char(d1 * 16 + d2)
  }
}

///|
fn is_valid_unicode_prop(name : String) -> Bool {
  match name {
    "L"
    | "Letter"
    | "Lu"
    | "Ll"
    | "N"
    | "Number"
    | "Nd"
    | "Digit"
    | "P"
    | "Punct"
    | "S"
    | "Symbol"
    | "Z"
    | "Space"
    | "C"
    | "Control"
    | "Han"
    | "Latin"
    | "Greek"
    | "Cyrillic"
    | "Hiragana"
    | "Katakana"
    | "ASCII" => true
    _ => false
  }
}

///|
fn Parser::parse_unicode_prop_name(
  self : Parser,
  start : Int32,
) -> String raise RegexError {
  if self.peek() == Some('{') {
    ignore(self.advance())
    let buf = StringBuilder()
    while true {
      match self.advance() {
        None => raise InvalidPattern("Unclosed `\\p{...}` property", start)
        Some('}') => break
        Some(c) => buf.write_char(c)
      }
    }
    let name = buf.to_string()
    if !is_valid_unicode_prop(name) {
      raise InvalidPattern("Unknown Unicode property `\{name}`", start)
    }
    name
  } else {
    match self.advance() {
      Some(c) => {
        let name = c.to_string()
        if !is_valid_unicode_prop(name) {
          raise InvalidPattern("Unknown Unicode property `\{name}`", start)
        }
        name
      }
      None => raise InvalidPattern("Truncated `\\p` property", start)
    }
  }
}

///|
fn Parser::parse_escape(self : Parser, start : Int32) -> Node raise RegexError {
  match self.advance() {
    None => raise InvalidPattern("Trailing backslash", start)
    Some('d') => Matcher(Class(false, [('0', '9')], [], false))
    Some('D') => Matcher(Class(true, [('0', '9')], [], false))
    Some('w') =>
      Matcher(
        Class(
          false,
          [('0', '9'), ('A', 'Z'), ('a', 'z'), ('_', '_')],
          [],
          false,
        ),
      )
    Some('W') =>
      Matcher(
        Class(true, [('0', '9'), ('A', 'Z'), ('a', 'z'), ('_', '_')], [], false),
      )
    Some('s') =>
      Matcher(
        Class(
          false,
          [
            (' ', ' '),
            ('\t', '\t'),
            ('\n', '\n'),
            ('\u000c', '\u000c'),
            ('\r', '\r'),
          ],
          [],
          false,
        ),
      )
    Some('S') =>
      Matcher(
        Class(
          true,
          [
            (' ', ' '),
            ('\t', '\t'),
            ('\n', '\n'),
            ('\u000c', '\u000c'),
            ('\r', '\r'),
          ],
          [],
          false,
        ),
      )
    Some('A') => AnchorStart
    Some('z') => AnchorEnd
    Some('b') => WordBoundary
    Some('B') => NonWordBoundary
    Some('a') => Matcher(Single('\u0007', false))
    Some('f') => Matcher(Single('\u000c', false))
    Some('n') => Matcher(Single('\n', false))
    Some('r') => Matcher(Single('\r', false))
    Some('t') => Matcher(Single('\t', false))
    Some('v') => Matcher(Single('\u000b', false))
    Some('x') => {
      let ch = self.parse_hex_escape(start)
      Matcher(Single(ch, self.case_insensitive))
    }
    Some('p') => {
      let name = self.parse_unicode_prop_name(start)
      Matcher(Class(false, [], [(name, false)], self.case_insensitive))
    }
    Some('P') => {
      let name = self.parse_unicode_prop_name(start)
      Matcher(Class(false, [], [(name, true)], self.case_insensitive))
    }
    Some('Q') => {
      let parts : Array[Node] = []
      while true {
        match self.peek() {
          None => break
          Some('\\') if self.peek_at(1) == Some('E') => {
            ignore(self.advance())
            ignore(self.advance())
            break
          }
          Some(c) => {
            ignore(self.advance())
            parts.push(Matcher(Single(c, self.case_insensitive)))
          }
        }
      }
      if parts.length() == 0 {
        Empty
      } else if parts.length() == 1 {
        parts[0]
      } else {
        Concat(parts)
      }
    }
    Some(c) if (c >= '1' && c <= '9') ||
      (c >= 'a' && c <= 'z') ||
      (c >= 'A' && c <= 'Z') =>
      raise InvalidPattern("Invalid escape sequence `\\\{c}`", start)
    Some(c) => Matcher(Single(c, self.case_insensitive))
  }
}

///|
fn posix_class_ranges(name : String) -> Array[(Char, Char)]? {
  match name {
    "alnum" => Some([('0', '9'), ('A', 'Z'), ('a', 'z')])
    "alpha" => Some([('A', 'Z'), ('a', 'z')])
    "ascii" => Some([('\u0000', '\u007f')])
    "blank" => Some([('\t', '\t'), (' ', ' ')])
    "cntrl" => Some([('\u0000', '\u001f'), ('\u007f', '\u007f')])
    "digit" => Some([('0', '9')])
    "graph" => Some([('!', '~')])
    "lower" => Some([('a', 'z')])
    "print" => Some([(' ', '~')])
    "punct" => Some([('!', '/'), (':', '@'), ('[', '`'), ('{', '~')])
    "space" => Some([('\t', '\r'), (' ', ' ')])
    "upper" => Some([('A', 'Z')])
    "word" => Some([('0', '9'), ('A', 'Z'), ('a', 'z'), ('_', '_')])
    "xdigit" => Some([('0', '9'), ('A', 'F'), ('a', 'f')])
    _ => None
  }
}

///|
fn Parser::try_parse_posix_class(
  self : Parser,
) -> (Array[(Char, Char)], Bool)? raise RegexError {
  if self.peek() != Some('[') || self.peek_at(1) != Some(':') {
    return None
  }
  let start = self.pos
  ignore(self.advance()) // '['
  ignore(self.advance()) // ':'
  let mut negated = false
  if self.peek() == Some('^') {
    negated = true
    ignore(self.advance())
  }
  let buf = StringBuilder()
  let mut closed = false
  while true {
    match self.peek() {
      None => break
      Some(':') if self.peek_at(1) == Some(']') => {
        ignore(self.advance())
        ignore(self.advance())
        closed = true
        break
      }
      Some(c) => {
        ignore(self.advance())
        buf.write_char(c)
      }
    }
  }
  if !closed {
    raise InvalidPattern("Unclosed POSIX character class `[:...:]`", start)
  }
  let name = buf.to_string()
  match posix_class_ranges(name) {
    Some(r) => Some((r, negated))
    None =>
      raise InvalidPattern("Unknown POSIX character class `\{name}`", start)
  }
}

///|
fn Parser::parse_char_class(
  self : Parser,
  start : Int32,
) -> Node raise RegexError {
  let mut negated = false
  if self.peek() == Some('^') {
    negated = true
    ignore(self.advance())
  }
  let ranges : Array[(Char, Char)] = []
  let props : Array[(String, Bool)] = []
  let mut first = true
  while true {
    match self.peek() {
      None => raise InvalidPattern("Unclosed character class `[`", start)
      Some(']') if !first => {
        ignore(self.advance())
        break
      }
      _ => {
        first = false
        // Check POSIX character class `[:alpha:]`
        match self.try_parse_posix_class() {
          Some((posix_ranges, posix_neg)) => {
            if !posix_neg {
              for i = 0; i < posix_ranges.length(); i = i + 1 {
                ranges.push(posix_ranges[i])
              }
            } else {
              // Negated POSIX class represented via complement ranges over ASCII + Unicode
              let comp = complement_ranges(posix_ranges)
              for i = 0; i < comp.length(); i = i + 1 {
                ranges.push(comp[i])
              }
            }
            continue
          }
          None => ()
        }
        let (item_ranges, item_props) = self.parse_class_item()
        if item_props.length() > 0 {
          for i = 0; i < item_props.length(); i = i + 1 {
            props.push(item_props[i])
          }
          continue
        }
        if item_ranges.length() == 1 &&
          item_ranges[0].0 == item_ranges[0].1 &&
          self.peek() == Some('-') {
          let lo = item_ranges[0].0
          let dash_pos = self.pos
          ignore(self.advance())
          if self.peek() == Some(']') {
            ranges.push((lo, lo))
            ranges.push(('-', '-'))
          } else {
            let (hi_ranges, hi_props) = self.parse_class_item()
            if hi_props.length() == 0 &&
              hi_ranges.length() == 1 &&
              hi_ranges[0].0 == hi_ranges[0].1 {
              let hi = hi_ranges[0].0
              if hi.to_int() < lo.to_int() {
                raise InvalidPattern(
                  "Invalid character range in `[...]`", dash_pos,
                )
              }
              ranges.push((lo, hi))
            } else {
              raise InvalidPattern(
                "Invalid range endpoint in `[...]`", dash_pos,
              )
            }
          }
        } else {
          for i = 0; i < item_ranges.length(); i = i + 1 {
            ranges.push(item_ranges[i])
          }
        }
      }
    }
  }
  Matcher(Class(negated, ranges, props, self.case_insensitive))
}

///|
fn complement_ranges(src : Array[(Char, Char)]) -> Array[(Char, Char)] {
  let sorted : Array[(Int32, Int32)] = []
  for i = 0; i < src.length(); i = i + 1 {
    sorted.push((src[i].0.to_int(), src[i].1.to_int()))
  }
  sorted.sort_by(fn(a, b) { a.0.compare(b.0) })
  let out : Array[(Char, Char)] = []
  let mut cursor : Int32 = 0
  for i = 0; i < sorted.length(); i = i + 1 {
    let (lo, hi) = sorted[i]
    if lo > cursor {
      out.push((Int32::unsafe_to_char(cursor), Int32::unsafe_to_char(lo - 1)))
    }
    if hi + 1 > cursor {
      cursor = hi + 1
    }
  }
  if cursor <= 0x10FFFF {
    out.push((Int32::unsafe_to_char(cursor), Int32::unsafe_to_char(0x10FFFF)))
  }
  out
}

///|
fn Parser::parse_class_item(
  self : Parser,
) -> (Array[(Char, Char)], Array[(String, Bool)]) raise RegexError {
  let start = self.pos
  match self.advance() {
    None => raise InvalidPattern("Unexpected end in character class", start)
    Some('\\') =>
      match self.advance() {
        None => raise InvalidPattern("Trailing backslash in class", start)
        Some('d') => ([('0', '9')], [])
        Some('D') => (complement_ranges([('0', '9')]), [])
        Some('w') => ([('0', '9'), ('A', 'Z'), ('a', 'z'), ('_', '_')], [])
        Some('W') =>
          (
            complement_ranges([('0', '9'), ('A', 'Z'), ('a', 'z'), ('_', '_')]),
            [],
          )
        Some('s') =>
          (
            [
              (' ', ' '),
              ('\t', '\t'),
              ('\n', '\n'),
              ('\u000c', '\u000c'),
              ('\r', '\r'),
            ],
            [],
          )
        Some('S') =>
          (
            complement_ranges([
              (' ', ' '),
              ('\t', '\t'),
              ('\n', '\n'),
              ('\u000c', '\u000c'),
              ('\r', '\r'),
            ]),
            [],
          )
        Some('a') => ([('\u0007', '\u0007')], [])
        Some('f') => ([('\u000c', '\u000c')], [])
        Some('n') => ([('\n', '\n')], [])
        Some('r') => ([('\r', '\r')], [])
        Some('t') => ([('\t', '\t')], [])
        Some('v') => ([('\u000b', '\u000b')], [])
        Some('x') => {
          let ch = self.parse_hex_escape(start)
          ([(ch, ch)], [])
        }
        Some('p') => {
          let name = self.parse_unicode_prop_name(start)
          ([], [(name, false)])
        }
        Some('P') => {
          let name = self.parse_unicode_prop_name(start)
          ([], [(name, true)])
        }
        Some(c) => ([(c, c)], [])
      }
    Some(c) => ([(c, c)], [])
  }
}

///|
const MAX_NFA_INSTRUCTIONS : Int32 = 8192

///|
const MAX_EMIT_STEPS : Int32 = 16384

///|
fn check_emit_budget(
  prog : Array[Inst],
  steps : Ref[Int32],
) -> Unit raise RegexError {
  steps.val = steps.val + 1
  if steps.val > MAX_EMIT_STEPS {
    raise InvalidPattern(
      "Compiled NFA exceeds compilation budget (\{MAX_EMIT_STEPS} steps)",
      0,
    )
  }
  if prog.length() >= MAX_NFA_INSTRUCTIONS {
    raise InvalidPattern(
      "Compiled NFA exceeds instruction limit (\{MAX_NFA_INSTRUCTIONS})",
      0,
    )
  }
}

///|
fn emit_node(
  node : Node,
  prog : Array[Inst],
  steps : Ref[Int32],
) -> Unit raise RegexError {
  check_emit_budget(prog, steps)
  match node {
    Empty => ()
    Matcher(m) => prog.push(Consume(m))
    AnchorStart => prog.push(AssertStart)
    AnchorEnd => prog.push(AssertEnd)
    AnchorLineStart => prog.push(AssertLineStart)
    AnchorLineEnd => prog.push(AssertLineEnd)
    WordBoundary => prog.push(AssertWordBoundary)
    NonWordBoundary => prog.push(AssertNonWordBoundary)
    Concat(parts) =>
      for i = 0; i < parts.length(); i = i + 1 {
        emit_node(parts[i], prog, steps)
      }
    Alt(branches) => {
      if branches.length() == 0 {
        return
      }
      if branches.length() == 1 {
        emit_node(branches[0], prog, steps)
        return
      }
      let jmp_patches : Array[Int32] = []
      for i = 0; i < branches.length() - 1; i = i + 1 {
        check_emit_budget(prog, steps)
        let split_idx = prog.length()
        prog.push(Split(0, 0))
        let left_start = prog.length()
        emit_node(branches[i], prog, steps)
        let jmp_idx = prog.length()
        prog.push(Jmp(0))
        jmp_patches.push(jmp_idx)
        let right_start = prog.length()
        prog[split_idx] = Split(left_start, right_start)
      }
      emit_node(branches[branches.length() - 1], prog, steps)
      let end_pc = prog.length()
      for i = 0; i < jmp_patches.length(); i = i + 1 {
        prog[jmp_patches[i]] = Jmp(end_pc)
      }
    }
    Repeat(Empty, _, _) => ()
    Repeat(_, 0, Some(0)) => ()
    Repeat(inner, min_rep, max_rep) => {
      for _i = 0; _i < min_rep; _i = _i + 1 {
        emit_node(inner, prog, steps)
      }
      match max_rep {
        None => {
          check_emit_budget(prog, steps)
          let loop_start = prog.length()
          let split_idx = prog.length()
          prog.push(Split(0, 0))
          let body_start = prog.length()
          emit_node(inner, prog, steps)
          prog.push(Jmp(loop_start))
          let after = prog.length()
          prog[split_idx] = Split(body_start, after)
        }
        Some(max_val) => {
          let opt_count = max_val - min_rep
          for _i = 0; _i < opt_count; _i = _i + 1 {
            check_emit_budget(prog, steps)
            let split_idx = prog.length()
            prog.push(Split(0, 0))
            let body_start = prog.length()
            emit_node(inner, prog, steps)
            let after = prog.length()
            prog[split_idx] = Split(body_start, after)
          }
        }
      }
    }
  }
}

///|
/// Compiles a TraceQL / RE2 regular expression into a bounded linear-time Thompson NFA.
/// Pass `dot_matches_nl=true` for TraceQL / PromQL default `(?s)` semantics (where `.`
/// matches newlines unless disabled with `(?-s)`).
pub fn Regex::compile(
  pattern : String,
  dot_matches_nl~ : Bool = false,
) -> Regex raise RegexError {
  if pattern.length() > MAX_PATTERN_LEN {
    raise InvalidPattern(
      "Regex pattern exceeds maximum length (\{MAX_PATTERN_LEN} chars)",
      0,
    )
  }
  let parser = Parser::new(pattern, dot_matches_nl)
  let ast = parser.parse_alt()
  if parser.pos < parser.chars.length() {
    raise InvalidPattern("Unexpected trailing token", parser.pos)
  }
  let program : Array[Inst] = []
  let steps : Ref[Int32] = Ref(0)
  emit_node(ast, program, steps)
  program.push(Match)
  { pattern, program, has_meta: parser.has_meta, }
}

///|
/// Unicode-aware case folding for ASCII, Latin-1 Supplement, Greek, and Cyrillic.
fn fold_char(c : Char) -> Char {
  let code = c.to_int()
  if code >= 0x41 && code <= 0x5A {
    Int32::unsafe_to_char(code + 32)
  } else if (code >= 0xC0 && code <= 0xD6) || (code >= 0xD8 && code <= 0xDE) {
    Int32::unsafe_to_char(code + 32)
  } else if (code >= 0x0391 && code <= 0x03A1) ||
    (code >= 0x03A3 && code <= 0x03AB) {
    Int32::unsafe_to_char(code + 32)
  } else if code >= 0x0410 && code <= 0x042F {
    Int32::unsafe_to_char(code + 32)
  } else {
    c
  }
}

///|
fn matches_unicode_prop(name : String, ch : Char) -> Bool {
  let cp = ch.to_int()
  match name {
    "ASCII" => cp <= 0x7F
    "Lu" =>
      (cp >= 0x41 && cp <= 0x5A) ||
      (cp >= 0xC0 && cp <= 0xD6) ||
      (cp >= 0xD8 && cp <= 0xDE) ||
      (cp >= 0x0391 && cp <= 0x03A1) ||
      (cp >= 0x03A3 && cp <= 0x03AB) ||
      (cp >= 0x0410 && cp <= 0x042F)
    "Ll" =>
      (cp >= 0x61 && cp <= 0x7A) ||
      (cp >= 0xDF && cp <= 0xF6) ||
      (cp >= 0xF8 && cp <= 0xFF) ||
      (cp >= 0x03B1 && cp <= 0x03C9) ||
      (cp >= 0x0430 && cp <= 0x044F)
    "Latin" =>
      (cp >= 0x41 && cp <= 0x5A) ||
      (cp >= 0x61 && cp <= 0x7A) ||
      (cp >= 0xC0 && cp <= 0x024F)
    "Greek" => cp >= 0x0370 && cp <= 0x03FF
    "Cyrillic" => cp >= 0x0400 && cp <= 0x04FF
    "Han" =>
      (cp >= 0x4E00 && cp <= 0x9FFF) ||
      (cp >= 0x3400 && cp <= 0x4DBF) ||
      (cp >= 0xF900 && cp <= 0xFAFF)
    "Hiragana" => cp >= 0x3040 && cp <= 0x309F
    "Katakana" => cp >= 0x30A0 && cp <= 0x30FF
    "L" | "Letter" =>
      matches_unicode_prop("Latin", ch) ||
      matches_unicode_prop("Greek", ch) ||
      matches_unicode_prop("Cyrillic", ch) ||
      matches_unicode_prop("Han", ch) ||
      matches_unicode_prop("Hiragana", ch) ||
      matches_unicode_prop("Katakana", ch) ||
      (cp >= 0xAC00 && cp <= 0xD7AF)
    "Nd" | "Digit" =>
      (cp >= 0x30 && cp <= 0x39) || (cp >= 0xFF10 && cp <= 0xFF19)
    "N" | "Number" =>
      matches_unicode_prop("Nd", ch) ||
      (cp >= 0x2150 && cp <= 0x218F) ||
      (cp >= 0x00B2 && cp <= 0x00B3) ||
      cp == 0x00B9
    "Z" | "Space" =>
      cp == 0x20 || cp == 0xA0 || cp == 0x3000 || (cp >= 0x2000 && cp <= 0x200A)
    "C" | "Control" => (cp >= 0x00 && cp <= 0x1F) || (cp >= 0x7F && cp <= 0x9F)
    "P" | "Punct" =>
      (cp >= 0x21 && cp <= 0x2F) ||
      (cp >= 0x3A && cp <= 0x40) ||
      (cp >= 0x5B && cp <= 0x60) ||
      (cp >= 0x7B && cp <= 0x7E) ||
      (cp >= 0x2000 && cp <= 0x206F) ||
      (cp >= 0x3001 && cp <= 0x303F) ||
      (cp >= 0xFF01 && cp <= 0xFF0F)
    "S" | "Symbol" =>
      cp == 0x24 ||
      cp == 0x2B ||
      (cp >= 0x3C && cp <= 0x3E) ||
      cp == 0x5E ||
      cp == 0x60 ||
      cp == 0x7C ||
      cp == 0x7E ||
      (cp >= 0x2190 && cp <= 0x2BFF) ||
      (cp >= 0x1F300 && cp <= 0x1FAFF)
    _ => false
  }
}

///|
fn is_word_char(ch : Char) -> Bool {
  (ch >= 'a' && ch <= 'z') ||
  (ch >= 'A' && ch <= 'Z') ||
  (ch >= '0' && ch <= '9') ||
  ch == '_'
}

///|
fn matches_char(m : CharMatcher, ch : Char) -> Bool {
  match m {
    AnyChar(dot_nl) => dot_nl || ch != '\n'
    Single(target, ci) =>
      if ci {
        fold_char(ch) == fold_char(target)
      } else {
        ch == target
      }
    Class(negated, ranges, props, ci) => {
      let c = if ci { fold_char(ch) } else { ch }
      let mut hit = false
      for i = 0; i < ranges.length(); i = i + 1 {
        let (lo, hi) = ranges[i]
        let rlo = if ci { fold_char(lo) } else { lo }
        let rhi = if ci { fold_char(hi) } else { hi }
        if c >= rlo && c <= rhi {
          hit = true
          break
        }
      }
      if !hit {
        for i = 0; i < props.length(); i = i + 1 {
          let (pname, pneg) = props[i]
          let pm = if ci && (pname == "Lu" || pname == "Ll") {
            matches_unicode_prop("Lu", ch) || matches_unicode_prop("Ll", ch)
          } else {
            matches_unicode_prop(pname, ch)
          }
          let ok = if pneg { !pm } else { pm }
          if ok {
            hit = true
            break
          }
        }
      }
      if negated {
        !hit
      } else {
        hit
      }
    }
  }
}

///|
fn add_state(
  program : Array[Inst],
  states : Array[Int32],
  visited : Array[Int32],
  gen : Int32,
  start_pc : Int32,
  chars : Array[Char],
  pos : Int32,
  len : Int32,
) -> Unit {
  let work : Array[Int32] = [start_pc]
  while work.length() > 0 {
    let pc = work.pop().unwrap()
    if pc < 0 || pc >= program.length() || visited[pc] == gen {
      continue
    }
    visited[pc] = gen
    match program[pc] {
      Jmp(target) => work.push(target)
      Split(a, b) => {
        work.push(b)
        work.push(a)
      }
      AssertStart => if pos == 0 { work.push(pc + 1) }
      AssertEnd => if pos == len { work.push(pc + 1) }
      AssertLineStart =>
        if pos == 0 || (pos > 0 && chars[pos - 1] == '\n') {
          work.push(pc + 1)
        }
      AssertLineEnd =>
        if pos == len || (pos < len && chars[pos] == '\n') {
          work.push(pc + 1)
        }
      AssertWordBoundary => {
        let prev_w = pos > 0 && is_word_char(chars[pos - 1])
        let next_w = pos < len && is_word_char(chars[pos])
        if prev_w != next_w {
          work.push(pc + 1)
        }
      }
      AssertNonWordBoundary => {
        let prev_w = pos > 0 && is_word_char(chars[pos - 1])
        let next_w = pos < len && is_word_char(chars[pos])
        if prev_w == next_w {
          work.push(pc + 1)
        }
      }
      _ => states.push(pc)
    }
  }
}

///|
/// Unanchored substring match (searches for a match anywhere inside `input`).
pub fn Regex::is_match(self : Regex, input : String) -> Bool {
  let chars = input.to_array()
  let n = chars.length()
  let prog_len = self.program.length()
  let visited : Array[Int32] = Array::make(prog_len, 0)
  let mut gen = 1
  let mut current : Array[Int32] = []
  let mut next : Array[Int32] = []

  add_state(self.program, current, visited, gen, 0, chars, 0, n)
  for i = 0; i <= n; i = i + 1 {
    for j = 0; j < current.length(); j = j + 1 {
      if self.program[current[j]] is Match {
        return true
      }
    }
    if i == n {
      break
    }
    let ch = chars[i]
    gen = gen + 1
    next.clear()
    for j = 0; j < current.length(); j = j + 1 {
      let pc = current[j]
      match self.program[pc] {
        Consume(m) =>
          if matches_char(m, ch) {
            add_state(self.program, next, visited, gen, pc + 1, chars, i + 1, n)
          }
        _ => ()
      }
    }
    add_state(self.program, next, visited, gen, 0, chars, i + 1, n)
    let tmp = current
    current = next
    next = tmp
  }
  false
}

///|
/// Full-string match (equivalent to anchoring with `^(?:pattern)$`).
pub fn Regex::is_full_match(self : Regex, input : String) -> Bool {
  let chars = input.to_array()
  let n = chars.length()
  let prog_len = self.program.length()
  let visited : Array[Int32] = Array::make(prog_len, 0)
  let mut gen = 1
  let mut current : Array[Int32] = []
  let mut next : Array[Int32] = []
  add_state(self.program, current, visited, gen, 0, chars, 0, n)
  for i = 0; i < n; i = i + 1 {
    let ch = chars[i]
    gen = gen + 1
    next.clear()
    for j = 0; j < current.length(); j = j + 1 {
      let pc = current[j]
      match self.program[pc] {
        Consume(m) =>
          if matches_char(m, ch) {
            add_state(self.program, next, visited, gen, pc + 1, chars, i + 1, n)
          }
        _ => ()
      }
    }
    let tmp = current
    current = next
    next = tmp
    if current.length() == 0 {
      return false
    }
  }
  for j = 0; j < current.length(); j = j + 1 {
    if self.program[current[j]] is Match {
      return true
    }
  }
  false
}
