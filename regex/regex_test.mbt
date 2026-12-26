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

///|
test "regex empty pattern, anchors, and escaped metacharacters" {
  let empty = @regex.Regex::compile("")
  assert_true(empty.is_match(""))
  assert_true(empty.is_match("anything"))
  let exact_dot = @regex.Regex::compile("^v1\\.2\\.3\\+build$")
  assert_true(exact_dot.is_match("v1.2.3+build"))
  assert_true(!exact_dot.is_match("v1X2.3+build"))
}

///|
test "regex brace quantifiers exact, open-ended, and bounded" {
  let r1 = @regex.Regex::compile("^[a-f0-9]{4}$")
  assert_true(r1.is_match("dead"))
  assert_true(!r1.is_match("dea"))
  assert_true(!r1.is_match("dead0"))
  let r2 = @regex.Regex::compile("^err_[0-9]{2,}$")
  assert_true(r2.is_match("err_42"))
  assert_true(r2.is_match("err_50023"))
  assert_true(!r2.is_match("err_5"))
  let r3 = @regex.Regex::compile("^a{0,2}b$")
  assert_true(r3.is_match("b"))
  assert_true(r3.is_match("ab"))
  assert_true(r3.is_match("aab"))
  assert_true(!r3.is_match("aaab"))
}

///|
test "regex lazy quantifiers, empty branches, and unicode literals" {
  let lazy_re = @regex.Regex::compile("a+?b")
  assert_true(lazy_re.is_match("aaab"))
  let opt_branch = @regex.Regex::compile("^(http|https|)$")
  assert_true(opt_branch.is_match(""))
  assert_true(opt_branch.is_match("https"))
  assert_true(!opt_branch.is_match("ftp"))
  let uni = @regex.Regex::compile("订单-(支付|退款)")
  assert_true(uni.is_match("服务:订单-支付成功"))
  assert_true(uni.is_match("订单-退款"))
  assert_true(!uni.is_match("订单-发货"))
}

///|
test "regex class edge cases: trailing dash, shorthand escapes, and nested loops" {
  let dash = @regex.Regex::compile("^[a-z0-9-]+$")
  assert_true(dash.is_match("api-gateway-01"))
  let ws = @regex.Regex::compile("\\w+\\s+\\d+")
  assert_true(ws.is_match("status   502"))
  assert_true(!ws.is_match("status502"))
  // Nested nullable loop must never hang
  let nested = @regex.Regex::compile("^(a*)*b$")
  assert_true(!nested.is_match(String::make(80, 'a') + "c"))
  assert_true(nested.is_match(String::make(80, 'a') + "b"))
}
