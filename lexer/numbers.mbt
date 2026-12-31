///|
const NS_PER_MS : Int64 = 1_000_000L

///|
const NS_PER_SECOND : Int64 = 1_000_000_000L

///|
const NS_PER_MINUTE : Int64 = 60_000_000_000L

///|
const NS_PER_HOUR : Int64 = 3_600_000_000_000L

///|
const NS_PER_DAY : Int64 = 86_400_000_000_000L

///|
const MAX_INT64 : Int64 = 9_223_372_036_854_775_807L

///|
/// `a * b + c` for non-negative operands, or `None` when it exceeds Int64.
fn checked_mul_add(a : Int64, b : Int64, c : Int64) -> Int64? {
  if b != 0L && a > MAX_INT64 / b {
    return None
  }
  let product = a * b
  if product > MAX_INT64 - c {
    None
  } else {
    Some(product + c)
  }
}

///|
fn digits_to_int64(chars : Array[Char], from : Int32, to : Int32) -> Int64? {
  let mut value = 0L
  for i = from; i < to; i = i + 1 {
    let digit = (chars[i].to_int() - '0'.to_int()).to_int64()
    match checked_mul_add(value, 10L, digit) {
      Some(v) => value = v
      None => return None
    }
  }
  Some(value)
}

///|
/// Unit suffix at `at`, as `(nanoseconds, width)`, for the clock-style syntax.
fn clock_unit_at(chars : Array[Char], at : Int32) -> (Int64, Int32)? {
  if at >= chars.length() {
    return None
  }
  let second = at + 1 < chars.length() && chars[at + 1] == 's'
  match chars[at] {
    'n' if second => Some((1L, 2))
    'u' | 'µ' if second => Some((1_000L, 2))
    'm' => if second { Some((NS_PER_MS, 2)) } else { Some((NS_PER_MINUTE, 1)) }
    's' => Some((NS_PER_SECOND, 1))
    'h' => Some((NS_PER_HOUR, 1))
    _ => None
  }
}

///|
/// Clock-style durations: any sequence of `<decimal><unit>` with units from
/// `ns` to `h`, in any order (`1h30m`, `1.5s`, `1ms1s`).
fn parse_clock_duration(chars : Array[Char]) -> Int64? {
  let mut total = 0L
  let mut i = 0
  let n = chars.length()
  while i < n {
    let int_start = i
    while i < n && is_digit(chars[i]) {
      i = i + 1
    }
    let int_end = i
    let mut frac_start = i
    let mut frac_end = i
    if i < n && chars[i] == '.' {
      i = i + 1
      frac_start = i
      while i < n && is_digit(chars[i]) {
        i = i + 1
      }
      frac_end = i
    }
    if int_end == int_start && frac_end == frac_start {
      return None
    }
    let (unit, width) = match clock_unit_at(chars, i) {
      Some(u) => u
      None => return None
    }
    i = i + width
    let whole = match digits_to_int64(chars, int_start, int_end) {
      Some(v) => v
      None => return None
    }
    let mut fraction = 0.0
    let mut scale = 1.0
    for k = frac_start; k < frac_end; k = k + 1 {
      let digit = (chars[k].to_int() - '0'.to_int()).to_double()
      fraction = fraction * 10.0 + digit
      scale = scale * 10.0
    }
    // The fractional part truncates towards zero, so `0.5ns` is `0ns`.
    let frac_ns = (fraction * (unit.to_double() / scale)).to_int64()
    let part = match checked_mul_add(whole, unit, frac_ns) {
      Some(v) => v
      None => return None
    }
    total = match checked_mul_add(total, 1L, part) {
      Some(v) => v
      None => return None
    }
  }
  Some(total)
}

///|
/// Calendar-style durations: whole numbers with units `y w d h m s ms`, each at
/// most once and in that order (`1d12h`, `2w`).
fn parse_calendar_duration(chars : Array[Char]) -> Int64? {
  let units : Array[(String, Int64)] = [
    ("y", NS_PER_DAY * 365L),
    ("w", NS_PER_DAY * 7L),
    ("d", NS_PER_DAY),
    ("h", NS_PER_HOUR),
    ("m", NS_PER_MINUTE),
    ("s", NS_PER_SECOND),
    ("ms", NS_PER_MS),
  ]
  let n = chars.length()
  let mut total = 0L
  let mut i = 0
  let mut next_unit = 0
  while i < n {
    let int_start = i
    while i < n && is_digit(chars[i]) {
      i = i + 1
    }
    let int_end = i
    if int_end == int_start || i >= n {
      return None
    }
    let suffix = if chars[i] == 'm' && i + 1 < n && chars[i + 1] == 's' {
      i = i + 2
      "ms"
    } else {
      i = i + 1
      chars[i - 1].to_string()
    }
    let mut unit_ns = 0L
    while next_unit < units.length() {
      let (name, ns) = units[next_unit]
      next_unit = next_unit + 1
      if name == suffix {
        unit_ns = ns
        break
      }
    }
    if unit_ns == 0L {
      return None
    }
    let whole = match digits_to_int64(chars, int_start, int_end) {
      Some(v) => v
      None => return None
    }
    total = match checked_mul_add(whole, unit_ns, total) {
      Some(v) => v
      None => return None
    }
  }
  Some(total)
}

///|
fn is_duration_char(c : Char) -> Bool {
  is_digit(c) ||
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  c == '.' ||
  c == 'µ'
}

///|
fn Lexer::take_digits(self : Lexer, buf : StringBuilder) -> Int32 {
  let mut count = 0
  while true {
    match self.peek() {
      Some(c) if is_digit(c) => {
        buf.write_char(c)
        count = count + 1
        ignore(self.advance())
      }
      _ => break
    }
  }
  count
}

///|
/// Reads an integer, float or duration literal. Integers are decimal only and
/// must fit in Int64; a leading zero is allowed unless the literal contains an
/// `8` or `9`, which the upstream scanner treats as a malformed octal number.
fn Lexer::read_number_or_duration(self : Lexer) -> Token raise LexError {
  let start = self.pos
  let line = self.line
  let col = self.col
  let buf = StringBuilder()
  let mut is_float = false
  ignore(self.take_digits(buf))
  if self.peek() == Some('.') {
    is_float = true
    buf.write_char('.')
    ignore(self.advance())
    ignore(self.take_digits(buf))
  }
  match self.peek() {
    Some('e' | 'E' as e) => {
      is_float = true
      buf.write_char(e)
      ignore(self.advance())
      match self.peek() {
        Some('+' | '-' as sign) => {
          buf.write_char(sign)
          ignore(self.advance())
        }
        _ => ()
      }
      if self.take_digits(buf) == 0 {
        raise InvalidNumber(
          buf.to_string(),
          SourceSpan::new(start, self.pos, line, col),
        )
      }
    }
    _ => ()
  }
  let raw = buf.to_string()

  // A duration is the longest run of digits, dots and unit letters.
  let mut run_end = self.pos
  while run_end < self.chars.length() && is_duration_char(self.chars[run_end]) {
    run_end = run_end + 1
  }
  if run_end > self.pos {
    let run : Array[Char] = []
    for i = start; i < run_end; i = i + 1 {
      run.push(self.chars[i])
    }
    let parsed = match parse_clock_duration(run) {
      Some(ns) => Some(ns)
      None => parse_calendar_duration(run)
    }
    match parsed {
      Some(ns) => {
        while self.pos < run_end {
          ignore(self.advance())
        }
        return {
          kind: DurationLit(ns),
          span: SourceSpan::new(start, self.pos, line, col),
        }
      }
      None =>
        raise InvalidDuration(
          String::from_array(run),
          SourceSpan::new(start, run_end, line, col),
        )
    }
  }
  let span = SourceSpan::new(start, self.pos, line, col)
  if self.peek() == Some('_') {
    raise InvalidNumber("\{raw}_", span)
  }
  if is_float {
    let digits = if raw.has_prefix(".") { "0\{raw}" } else { raw }
    let f = @string.parse_double(digits) catch {
      _ => raise InvalidNumber(raw, span)
    }
    if f.is_inf() {
      raise InvalidNumber(raw, span)
    }
    return { kind: FloatLit(f), span, }
  }
  let chars = raw.to_array()
  if chars.length() > 1 && chars[0] == '0' {
    for i = 0; i < chars.length(); i = i + 1 {
      if chars[i] > '7' {
        raise InvalidNumber(raw, span)
      }
    }
  }
  match digits_to_int64(chars, 0, chars.length()) {
    Some(v) => { kind: IntLit(v), span, }
    None => raise InvalidNumber(raw, span)
  }
}
