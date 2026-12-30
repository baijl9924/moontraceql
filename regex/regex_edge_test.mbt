///|
/// Targeted unit tests for Thompson NFA regex flags, character classes,
/// quantifiers, escapes, and error/limit guards.
test "regex: dot_matches_nl flag and inline (?s)/(?-s)/(?i)/(?m) toggles" {
  let re_default = @regex.Regex::compile("a.*b")
  assert_eq(re_default.is_full_match("a\nb"), false)
  assert_eq(re_default.is_full_match("axb"), true)

  let re_dotall = @regex.Regex::compile("a.*b", dot_matches_nl=true)
  assert_eq(re_dotall.is_full_match("a\nb"), true)

  let re_neg_s = @regex.Regex::compile("(?-s)a.*b", dot_matches_nl=true)
  assert_eq(re_neg_s.is_full_match("a\nb"), false)
  assert_eq(re_neg_s.is_full_match("axb"), true)

  let re_pos_s = @regex.Regex::compile("(?s)a.*b")
  assert_eq(re_pos_s.is_full_match("a\nb"), true)

  let re_icase = @regex.Regex::compile("(?i)hello-[a-z]+")
  assert_eq(re_icase.is_full_match("HeLLo-WoRLd"), true)
  assert_eq(re_icase.is_full_match("HELLO-123"), false)

  let re_scoped_icase = @regex.Regex::compile("(?i:abc)-def")
  assert_eq(re_scoped_icase.is_full_match("ABC-def"), true)
  assert_eq(re_scoped_icase.is_full_match("ABC-DEF"), false)

  let re_multiline = @regex.Regex::compile("(?m)^foo$")
  assert_eq(re_multiline.is_match("bar\nfoo\nbaz"), true)
  assert_eq(re_multiline.is_match("bar\nfoox\nbaz"), false)
  assert_eq(re_multiline.pattern(), "(?m)^foo$")
  assert_eq(re_multiline.has_metacharacters(), true)
}

///|
test "regex: character classes, negated classes, escapes, and bounded quantifiers" {
  let re_classes = @regex.Regex::compile("\\d+\\s+\\w+\\D\\W\\S")
  assert_eq(re_classes.is_full_match("42 \tfoo_1-!x"), true)
  assert_eq(re_classes.is_full_match("42 foo 123"), false)

  let re_neg = @regex.Regex::compile("[^0-9a-f]+")
  assert_eq(re_neg.is_full_match("XYZ!"), true)
  assert_eq(re_neg.is_full_match("a"), false)

  let re_bounds = @regex.Regex::compile("a{2,4}b{2}c{1,}d{0,2}")
  assert_eq(re_bounds.is_full_match("aaabbc"), true)
  assert_eq(re_bounds.is_full_match("aabbbcccdd"), false)
  assert_eq(re_bounds.is_full_match("aaaabbcccd"), true)
  assert_eq(re_bounds.is_full_match("abbc"), false)

  let re_noncap = @regex.Regex::compile("(?:foo|bar)+")
  assert_eq(re_noncap.is_full_match("foobarfoo"), true)

  let re_anchors = @regex.Regex::compile("^\\t\\n\\r\\.\\*\\+\\?\\(\\)\\[\\]$")
  assert_eq(re_anchors.is_full_match("\t\n\r.*+?()[]"), true)
}

///|
test "regex: syntax error diagnostics and malformed pattern rejection" {
  for
    bad in [
      "[unclosed", "(unclosed", "unmatched)", "*leading", "+leading", "?leading",
      "a{5,2}", "a{9999}", "(?z)abc", "\\", "[z-a]",
    ] {
    let ok = try {
      ignore(@regex.Regex::compile(bad))
      true
    } catch {
      e => {
        assert_true(Show::to_string(e).length() > 0)
        false
      }
    }
    assert_eq(ok, false)
  }
}
