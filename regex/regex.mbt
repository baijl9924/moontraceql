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
  AnyChar
  Single(Char, Bool)
  Class(Bool, Array[(Char, Char)], Bool)
}

///|
priv enum Node {
  Empty
  Matcher(CharMatcher)
  AnchorStart
  AnchorEnd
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
  Jmp(Int32)
  Split(Int32, Int32)
}

///|
/// Compiled linear-time Thompson NFA regular expression.
/// Uses bounded NFA compilation and generation-stamped state execution (no
/// exponential backtracking). Supports a practical RE2-style subset with ASCII
/// case-folding `(?i)` and bounded input/nesting limits.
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
  mut has_meta : Bool
  mut group_depth : Int32
}

///|
fn Parser::new(pattern : String) -> Parser {
  {
    chars: pattern.to_array(),
    pos: 0,
    case_insensitive: false,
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
      Matcher(AnyChar)
    }
    Some('^') => {
      self.has_meta = true
      AnchorStart
    }
    Some('$') => {
      self.has_meta = true
      AnchorEnd
    }
    Some('(') => {
      self.has_meta = true
      let saved_ci = self.case_insensitive
      let mut is_inline_flag_only = false
      if self.peek() == Some('?') {
        ignore(self.advance())
        match self.peek() {
          Some(':') => ignore(self.advance())
          Some('i') => {
            ignore(self.advance())
            self.case_insensitive = true
            match self.peek() {
              Some(')') => {
                ignore(self.advance())
                is_inline_flag_only = true
              }
              Some(':') => ignore(self.advance())
              _ =>
                raise InvalidPattern(
                  "Expected `:` or `)` after `(?i`",
                  self.pos,
                )
            }
          }
          _ => raise InvalidPattern("Unsupported group modifier", self.pos)
        }
      }
      if is_inline_flag_only {
        // `(?i)` toggles case insensitivity for the remainder of the current group.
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
fn Parser::parse_escape(self : Parser, start : Int32) -> Node raise RegexError {
  match self.advance() {
    None => raise InvalidPattern("Trailing backslash", start)
    Some('d') => Matcher(Class(false, [('0', '9')], false))
    Some('D') => Matcher(Class(true, [('0', '9')], false))
    Some('w') =>
      Matcher(
        Class(false, [('0', '9'), ('A', 'Z'), ('a', 'z'), ('_', '_')], false),
      )
    Some('W') =>
      Matcher(
        Class(true, [('0', '9'), ('A', 'Z'), ('a', 'z'), ('_', '_')], false),
      )
    Some('s') =>
      Matcher(
        Class(
          false,
          [(' ', ' '), ('\t', '\t'), ('\n', '\n'), ('\r', '\r')],
          false,
        ),
      )
    Some('S') =>
      Matcher(
        Class(
          true,
          [(' ', ' '), ('\t', '\t'), ('\n', '\n'), ('\r', '\r')],
          false,
        ),
      )
    Some('n') => Matcher(Single('\n', false))
    Some('r') => Matcher(Single('\r', false))
    Some('t') => Matcher(Single('\t', false))
    Some(c) => Matcher(Single(c, self.case_insensitive))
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
        let item_ranges = self.parse_class_item()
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
            let hi_ranges = self.parse_class_item()
            if hi_ranges.length() == 1 && hi_ranges[0].0 == hi_ranges[0].1 {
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
  Matcher(Class(negated, ranges, self.case_insensitive))
}

///|
fn Parser::parse_class_item(
  self : Parser,
) -> Array[(Char, Char)] raise RegexError {
  let start = self.pos
  match self.advance() {
    None => raise InvalidPattern("Unexpected end in character class", start)
    Some('\\') =>
      match self.advance() {
        None => raise InvalidPattern("Trailing backslash in class", start)
        Some('d') => [('0', '9')]
        Some('w') => [('0', '9'), ('A', 'Z'), ('a', 'z'), ('_', '_')]
        Some('s') => [(' ', ' '), ('\t', '\t'), ('\n', '\n'), ('\r', '\r')]
        Some('n') => [('\n', '\n')]
        Some('r') => [('\r', '\r')]
        Some('t') => [('\t', '\t')]
        Some(c) => [(c, c)]
      }
    Some(c) => [(c, c)]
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
      // Build a chain of Split instructions for n-way alternation.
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
/// Compiles a TraceQL / RE2-subset regular expression into a bounded Thompson NFA.
pub fn Regex::compile(pattern : String) -> Regex raise RegexError {
  if pattern.length() > MAX_PATTERN_LEN {
    raise InvalidPattern(
      "Regex pattern exceeds maximum length (\{MAX_PATTERN_LEN} chars)",
      0,
    )
  }
  let parser = Parser::new(pattern)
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
fn to_ascii_lower(c : Char) -> Char {
  if c >= 'A' && c <= 'Z' {
    Int32::unsafe_to_char(c.to_int() + 32)
  } else {
    c
  }
}

///|
fn matches_char(m : CharMatcher, ch : Char) -> Bool {
  match m {
    AnyChar => ch != '\n'
    Single(target, ci) =>
      if ci {
        to_ascii_lower(ch) == to_ascii_lower(target)
      } else {
        ch == target
      }
    Class(negated, ranges, ci) => {
      let c = if ci { to_ascii_lower(ch) } else { ch }
      let mut hit = false
      for i = 0; i < ranges.length(); i = i + 1 {
        let (lo, hi) = ranges[i]
        let rlo = if ci { to_ascii_lower(lo) } else { lo }
        let rhi = if ci { to_ascii_lower(hi) } else { hi }
        if c >= rlo && c <= rhi {
          hit = true
          break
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

  // Seed initial state at position 0
  add_state(self.program, current, visited, gen, 0, 0, n)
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
            add_state(self.program, next, visited, gen, pc + 1, i + 1, n)
          }
        _ => ()
      }
    }
    // Unanchored search: also allow a fresh match starting at position i + 1
    add_state(self.program, next, visited, gen, 0, i + 1, n)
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
  add_state(self.program, current, visited, gen, 0, 0, n)
  for i = 0; i < n; i = i + 1 {
    let ch = chars[i]
    gen = gen + 1
    next.clear()
    for j = 0; j < current.length(); j = j + 1 {
      let pc = current[j]
      match self.program[pc] {
        Consume(m) =>
          if matches_char(m, ch) {
            add_state(self.program, next, visited, gen, pc + 1, i + 1, n)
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
