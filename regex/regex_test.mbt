///|
test "literal, alternation, and grouping matches" {
  let r = @regex.Regex::compile("sql_(query|exec|migrate)")
  assert_true(r.is_match("run sql_query now"))
  assert_true(r.is_match("sql_exec"))
  assert_true(!r.is_match("sql_drop"))
  assert_true(r.has_metacharacters())
}

///|
test "character classes, negation, and escapes" {
  let r = @regex.Regex::compile("^/api/v[1-3]/[a-z_]+/\\d{2,4}$")
  assert_true(r.is_match("/api/v2/user_orders/404"))
  assert_true(!r.is_match("/api/v4/user_orders/404"))
  assert_true(!r.is_match("/api/v2/user_orders/1"))
  assert_true(!r.is_match("prefix/api/v2/user_orders/404"))
  let neg = @regex.Regex::compile("^[^0-9]+$")
  assert_true(neg.is_match("checkout-svc"))
  assert_true(!neg.is_match("checkout-svc-2"))
}

///|
test "case-insensitive inline flag and non-capturing groups" {
  let r = @regex.Regex::compile("(?i)(?:timeout|deadline) exceeded")
  assert_true(r.is_match("RPC TIMEOUT EXCEEDED"))
  assert_true(r.is_match("Deadline Exceeded while reading"))
  assert_true(!r.is_match("connection refused"))
}

///|
test "full match vs substring match" {
  let r = @regex.Regex::compile("payment")
  assert_true(!r.has_metacharacters())
  assert_true(r.is_match("payment-svc"))
  assert_true(!r.is_full_match("payment-svc"))
  assert_true(r.is_full_match("payment"))
}

///|
test "ReDoS-proof linear-time matching on pathological pattern" {
  let r = @regex.Regex::compile("^(a+)+b$")
  let evil = String::make(120, 'a') + "c"
  assert_true(!r.is_match(evil))
  let good = String::make(120, 'a') + "b"
  assert_true(r.is_match(good))
}

///|
test "invalid regex patterns raise RegexError" {
  let bad1 = Ok(@regex.Regex::compile("(unclosed")) catch { e => Err(e) }
  assert_true(bad1 is Err(_))
  let bad2 = Ok(@regex.Regex::compile("[z-a]")) catch { e => Err(e) }
  assert_true(bad2 is Err(_))
  let bad3 = Ok(@regex.Regex::compile("*leading")) catch { e => Err(e) }
  assert_true(bad3 is Err(_))
}
