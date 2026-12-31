///|
fn make_redos_pattern(n : Int32) -> String {
  let buf = StringBuilder()
  for _i = 0; _i < n; _i = _i + 1 {
    buf.write_string("a?")
  }
  for _i = 0; _i < n; _i = _i + 1 {
    buf.write_char('a')
  }
  buf.to_string()
}

///|
test "Thompson NFA handles classic Cox ReDoS (a?){25}a{25} in linear time" {
  let pat = make_redos_pattern(25)
  let re = @regex.Regex::compile(pat)
  assert_true(re.instruction_count() < 120)
  let matching = String::make(25, 'a')
  let non_matching = String::make(24, 'a') + "b"
  assert_true(re.is_full_match(matching))
  assert_true(!re.is_full_match(non_matching))
}

///|
test "Thompson NFA rejects exponential backtracking alternation (a|aa)+b without hang" {
  let re = @regex.Regex::compile("^(a|aa)+b$")
  let trap = String::make(40, 'a') + "c"
  assert_true(!re.is_match(trap))
  assert_true(re.is_match(String::make(40, 'a') + "b"))
}

///|
test "Regex::compile rejects nested quantifier bombs cleanly" {
  let res : Result[@regex.Regex, @regex.RegexError] = Ok(
    @regex.Regex::compile("(a{100}){100}"),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(InvalidPattern(msg, _)) =>
      assert_true(msg.contains("Nested repetitions exceed 1000 copies"))
    _ => fail("Expected InvalidPattern for quantifier bomb")
  }
}

///|
test "Regex::compile folds zero-width nested quantifier bombs cleanly without hang" {
  let re = @regex.Regex::compile("(((a{0}){1000}){1000}){1000}")
  assert_true(re.instruction_count() <= 4)
  assert_true(re.is_match("anything"))
}
