///|
/// Formats nanoseconds in clock notation with an exact decimal fraction, as
/// Tempo prints duration labels: `1h30m0s`, `1.5s`, `1.024µs`, `0s`.
pub fn format_duration_clock(ns : Int64) -> String {
  if ns == 0L {
    return "0s"
  }
  let sign = if ns < 0L { "-" } else { "" }
  let abs = if ns < 0L { -ns } else { ns }
  if abs < 1_000L {
    return "\{sign}\{abs}ns"
  }
  if abs < 1_000_000L {
    return "\{sign}\{decimal_fraction(abs, 1_000L, 3)}µs"
  }
  if abs < 1_000_000_000L {
    return "\{sign}\{decimal_fraction(abs, 1_000_000L, 6)}ms"
  }
  let total_seconds = abs / 1_000_000_000L
  let minutes = total_seconds / 60L
  let hours = minutes / 60L
  let within_minute = abs - minutes * 60_000_000_000L
  let seconds = "\{decimal_fraction(within_minute, 1_000_000_000L, 9)}s"
  if hours > 0L {
    "\{sign}\{hours}h\{minutes % 60L}m\{seconds}"
  } else if minutes > 0L {
    "\{sign}\{minutes}m\{seconds}"
  } else {
    "\{sign}\{seconds}"
  }
}

///|
/// `value / unit` in decimal with trailing zeros removed.
fn decimal_fraction(value : Int64, unit : Int64, digits : Int32) -> String {
  let whole = value / unit
  let rest = value % unit
  if rest == 0L {
    return whole.to_string()
  }
  let mut text = rest.to_string()
  while text.length() < digits {
    text = "0\{text}"
  }
  let chars = text.to_array()
  while chars.length() > 0 && chars[chars.length() - 1] == '0' {
    ignore(chars.pop())
  }
  "\{whole}.\{String::from_array(chars)}"
}
