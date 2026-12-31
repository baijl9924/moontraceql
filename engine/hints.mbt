///|
/// Parsed query execution hints from trailing `with (...)` clauses.
priv struct HintConfig {
  most_recent : Bool
  exemplars : Bool
  trace_sample : Double?
  span_sample : Double?
}

///|
fn extract_hints(hints : Array[@ast.QueryHint]) -> HintConfig {
  let mut most_recent = false
  let mut exemplars = false
  let mut trace_sample : Double? = None
  let mut span_sample : Double? = None
  for i = 0; i < hints.length(); i = i + 1 {
    let h = hints[i]
    match h.name {
      "most_recent" =>
        match h.value {
          Bool(b) => most_recent = b
          _ => ()
        }
      "exemplars" =>
        match h.value {
          Bool(b) => exemplars = b
          Int(n) => exemplars = n > 0L
          _ => ()
        }
      "sample" | "trace_sample" =>
        match h.value {
          Float(f) if f > 0.0 && f <= 1.0 => trace_sample = Some(f)
          Int(n) if n == 1L => trace_sample = Some(1.0)
          _ => ()
        }
      "span_sample" =>
        match h.value {
          Float(f) if f > 0.0 && f <= 1.0 => span_sample = Some(f)
          Int(n) if n == 1L => span_sample = Some(1.0)
          _ => ()
        }
      _ => ()
    }
  }
  { most_recent, exemplars, trace_sample, span_sample, }
}

///|
/// Deterministic FNV-1a hash mapped to [0.0, 1.0) for reproducible query hint sampling.
fn deterministic_unit_hash(key : String) -> Double {
  let mut h : UInt64 = 14695981039346656037UL
  let chars = key.to_array()
  for i = 0; i < chars.length(); i = i + 1 {
    h = h ^ chars[i].to_int().to_uint64()
    h = h * 1099511628211UL
  }
  (h % 1_000_000UL).to_double() / 1_000_000.0
}

///|
fn should_keep_sample(key : String, rate : Double?) -> Bool {
  match rate {
    None => true
    Some(r) if r >= 1.0 => true
    Some(r) if r <= 0.0 => false
    Some(r) => deterministic_unit_hash(key) < r
  }
}

///|
fn hint_metric_multiplier(cfg : HintConfig) -> Double {
  let mut mult = 1.0
  match cfg.trace_sample {
    Some(r) if r > 0.0 && r < 1.0 => mult = mult / r
    _ => ()
  }
  match cfg.span_sample {
    Some(r) if r > 0.0 && r < 1.0 => mult = mult / r
    _ => ()
  }
  mult
}
