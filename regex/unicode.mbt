///|
/// Sorted, disjoint code point ranges.
priv struct RuneSet {
  ranges : Array[(Int32, Int32)]
}

///|
/// Decodes `<gap>.<value>` pairs in base 36, where `x*n` repeats `x` n times.
fn decode_pairs(encoded : String) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let mut gap = 0
  let mut value = 0
  let mut current = 0
  let mut state = 0
  fn flush(repeat : Int32) -> Unit {
    for _i = 0; _i < repeat; _i = _i + 1 {
      out.push((gap, value))
    }
  }

  for c in encoded {
    match c {
      '.' => {
        gap = current
        current = 0
        state = 1
      }
      '*' => {
        value = current
        current = 0
        state = 2
      }
      ' ' => {
        if state == 1 {
          value = current
          flush(1)
        } else {
          flush(current)
        }
        current = 0
        state = 0
      }
      _ => {
        let digit = if c is ('0'..<='9') {
          c.to_int() - '0'.to_int()
        } else {
          c.to_int() - 'a'.to_int() + 10
        }
        current = current * 36 + digit
      }
    }
  }
  if state == 1 {
    value = current
    flush(1)
  } else if state == 2 {
    flush(current)
  }
  out
}

///|
fn decode_ranges(encoded : String) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let mut next = 0
  for pair in decode_pairs(encoded) {
    let (gap, extra) = pair
    let lo = next + gap
    out.push((lo, lo + extra))
    next = lo + extra + 1
  }
  out
}

///|
/// Sorts ranges and merges the ones that touch.
fn RuneSet::from_ranges(ranges : Array[(Int32, Int32)]) -> RuneSet {
  ranges.sort_by(fn(a, b) { a.0.compare(b.0) })
  let merged : Array[(Int32, Int32)] = []
  for r in ranges {
    let last = merged.length() - 1
    if last >= 0 && r.0 <= merged[last].1 + 1 {
      if r.1 > merged[last].1 {
        merged[last] = (merged[last].0, r.1)
      }
    } else {
      merged.push(r)
    }
  }
  { ranges: merged, }
}

///|
fn RuneSet::contains(self : RuneSet, code : Int32) -> Bool {
  let mut lo = 0
  let mut hi = self.ranges.length() - 1
  while lo <= hi {
    let mid = (lo + hi) / 2
    let (start, end) = self.ranges[mid]
    if code < start {
      hi = mid - 1
    } else if code > end {
      lo = mid + 1
    } else {
      return true
    }
  }
  false
}

///|
let rune_sets : Map[String, RuneSet] = Map([])

///|
/// Two-letter categories that make up a one-letter one (or `LC`).
fn category_members(name : String) -> Array[String] {
  match name {
    "C" => ["Cc", "Cf", "Cn", "Co", "Cs"]
    "L" => ["Ll", "Lm", "Lo", "Lt", "Lu"]
    "LC" => ["Ll", "Lt", "Lu"]
    "M" => ["Mc", "Me", "Mn"]
    "N" => ["Nd", "Nl", "No"]
    "P" => ["Pc", "Pd", "Pe", "Pf", "Pi", "Po", "Ps"]
    "S" => ["Sc", "Sk", "Sm", "So"]
    "Z" => ["Zl", "Zp", "Zs"]
    _ => [name]
  }
}

///|
/// Characters with a Unicode property: a general category (`L`, `Lu`), a script
/// (`Greek`) or `Any`. Sets are decoded on first use.
fn unicode_property(name : String) -> RuneSet? {
  match rune_sets.get(name) {
    Some(set) => return Some(set)
    None => ()
  }
  let ranges : Array[(Int32, Int32)] = []
  if name == "Any" {
    ranges.push((0, 0x10FFFF))
  } else {
    for part in category_members(name) {
      let encoded = match encoded_category(part) {
        Some(e) => e
        None =>
          match encoded_script(part) {
            Some(e) => e
            None => return None
          }
      }
      ranges.append(decode_ranges(encoded))
    }
  }
  let set = RuneSet::from_ranges(ranges)
  rune_sets[name] = set
  Some(set)
}

///|
/// Simple case folding: each character's smallest equivalent, and for each
/// smallest equivalent all the characters that fold to it.
priv struct FoldTables {
  least : Map[Int32, Int32]
  members : Map[Int32, Array[Char]]
}

///|
let fold_tables : Ref[FoldTables?] = Ref(None)

///|
fn load_fold_tables() -> FoldTables {
  match fold_tables.val {
    Some(t) => return t
    None => ()
  }
  let least : Map[Int32, Int32] = Map([])
  let members : Map[Int32, Array[Char]] = Map([])
  let mut next = 0
  for pair in decode_pairs(ENCODED_FOLDS) {
    let code = next + pair.0
    let target = code - pair.1
    next = code + 1
    least[code] = target
    match members.get(target) {
      Some(list) => list.push(code.unsafe_to_char())
      None => members[target] = [target.unsafe_to_char(), code.unsafe_to_char()]
    }
  }
  let tables = { least, members, }
  fold_tables.val = Some(tables)
  tables
}

///|
/// Smallest character that case-insensitive matching treats as equal to `c`.
fn fold_char(c : Char) -> Char {
  if c.to_int() < 0x80 {
    return if c is ('a'..<='z') {
      (c.to_int() - 32).unsafe_to_char()
    } else {
      c
    }
  }
  match load_fold_tables().least.get(c.to_int()) {
    Some(code) => code.unsafe_to_char()
    None => c
  }
}

///|
/// Every character that case-insensitive matching treats as equal to `c`.
fn fold_orbit(c : Char) -> Array[Char] {
  let least = fold_char(c)
  match load_fold_tables().members.get(least.to_int()) {
    Some(list) => list
    None => [c]
  }
}
