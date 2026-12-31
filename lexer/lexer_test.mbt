///|
test "tokenize basic spanset with durations and regex" {
  let q =
    #|{ resource.service.name = "api-gateway" && duration > 250ms && name =~ `^/v[12]/.*` }
  let toks = @lexer.tokenize(q)
  assert_eq(toks[0].kind, LBrace)
  assert_eq(toks[1].kind, Ident("resource"))
  assert_eq(toks[2].kind, Dot)
  assert_eq(toks[3].kind, AttrName("service.name"))
  assert_eq(toks[4].kind, Eq)
  assert_eq(toks[5].kind, StringLit("api-gateway"))
  assert_eq(toks[6].kind, And)
  assert_eq(toks[7].kind, Ident("duration"))
  assert_eq(toks[8].kind, Gt)
  assert_eq(toks[9].kind, DurationLit(250_000_000L))
  assert_eq(toks[10].kind, And)
  assert_eq(toks[11].kind, Ident("name"))
  assert_eq(toks[12].kind, RegexEq)
  assert_eq(toks[13].kind, StringLit("^/v[12]/.*"))
  assert_eq(toks[14].kind, RBrace)
  assert_eq(toks[15].kind, Eof)
}

///|
test "tokenize compound durations, integers, floats, and intrinsics with colons" {
  let toks = @lexer.tokenize(
    "1m30s 1.5s 500ns 200us 255 2.5e-2 event:name 1. 0. 1.e2 .5 .95 .5s",
  )
  assert_eq(toks[0].kind, DurationLit(90_000_000_000L))
  assert_eq(toks[1].kind, DurationLit(1_500_000_000L))
  assert_eq(toks[2].kind, DurationLit(500L))
  assert_eq(toks[3].kind, DurationLit(200_000L))
  assert_eq(toks[4].kind, IntLit(255L))
  assert_eq(toks[5].kind, FloatLit(0.025))
  assert_eq(toks[6].kind, Ident("event:name"))
  assert_eq(toks[7].kind, FloatLit(1.0))
  assert_eq(toks[8].kind, FloatLit(0.0))
  assert_eq(toks[9].kind, FloatLit(100.0))
  assert_eq(toks[10].kind, FloatLit(0.5))
  assert_eq(toks[11].kind, FloatLit(0.95))
  assert_eq(toks[12].kind, DurationLit(500_000_000L))
}

///|
test "tokenize all structural and negated structural operators" {
  let toks = @lexer.tokenize(">> > << < ~ !>> !> !<< !< !~ | || &&")
  assert_eq(toks[0].kind, ShiftRight)
  assert_eq(toks[1].kind, Gt)
  assert_eq(toks[2].kind, ShiftLeft)
  assert_eq(toks[3].kind, Lt)
  assert_eq(toks[4].kind, Tilde)
  assert_eq(toks[5].kind, BangShiftRight)
  assert_eq(toks[6].kind, BangGt)
  assert_eq(toks[7].kind, BangShiftLeft)
  assert_eq(toks[8].kind, BangLt)
  assert_eq(toks[9].kind, BangTilde)
  assert_eq(toks[10].kind, Pipe)
  assert_eq(toks[11].kind, Or)
  assert_eq(toks[12].kind, And)
}

///|
test "tokenize skips line and block comments and tracks line numbers" {
  let q =
    #|// find slow errors
    #|{
    #|  /* span check */
    #|  status = error
    #|}
  let toks = @lexer.tokenize(q)
  assert_eq(toks[0].kind, LBrace)
  assert_eq(toks[0].span.line, 2)
  assert_eq(toks[1].kind, Ident("status"))
  assert_eq(toks[1].span.line, 4)
}

///|
test "lexer reports errors on unterminated strings and unexpected chars" {
  let bad1 = Ok(@lexer.tokenize("{ name = \"unterminated }")) catch {
    e => Err(e)
  }
  assert_true(bad1 is Err(_))
  let bad2 = Ok(@lexer.tokenize("{ a @ b }")) catch { e => Err(e) }
  assert_true(bad2 is Err(_))
}

///|
test "tokenize unicode microsecond unit and multi-unit compound duration" {
  let toks = @lexer.tokenize("250µs 1h2m3s500ms")
  assert_eq(toks[0].kind, DurationLit(250_000L))
  assert_eq(toks[1].kind, DurationLit(3_723_500_000_000L))
}

///|
test "tokenize string escapes, boolean/nil keywords, and Prometheus duration units" {
  let toks = @lexer.tokenize("\"a\\nb\\t\\\"c\\\\\" true false nil 1d 2w")
  assert_eq(toks[0].kind, StringLit("a\nb\t\"c\\"))
  assert_eq(toks[1].kind, BoolLit(true))
  assert_eq(toks[2].kind, BoolLit(false))
  assert_eq(toks[3].kind, NilLit)
  assert_eq(toks[4].kind, DurationLit(86_400_000_000_000L))
  assert_eq(toks[5].kind, DurationLit(1_209_600_000_000_000L))
}

///|
test "lexer error cases: unterminated block comment, bad hex, bad escape" {
  let e1 = Ok(@lexer.tokenize("/* never closed")) catch { e => Err(e) }
  assert_true(e1 is Err(_))
  let e2 = Ok(@lexer.tokenize("0x")) catch { e => Err(e) }
  assert_true(e2 is Err(_))
  let e3 = Ok(@lexer.tokenize("\"\\q\"")) catch { e => Err(e) }
  assert_true(e3 is Err(_))
  let e4 = Ok(@lexer.tokenize("&")) catch { e => Err(e) }
  assert_true(e4 is Err(_))
}

///|
test "format_diagnostic renders line, column, and caret underline" {
  let src = "{ status = error }\n{ name = @ }"
  let sp = @lexer.SourceSpan::new(28, 29, 2, 10)
  let out = @lexer.format_diagnostic(src, sp, "Unexpected character '@'")
  assert_true(out.contains("line 2, col 10"))
  assert_true(out.contains("{ name = @ }"))
  assert_true(out.contains("^"))
}

///|
test "numbers Tempo's grammar rejects" {
  for source in ["0xff", "08", "1_000", "9223372036854775808"] {
    let accepted = try {
      @lexer.tokenize(source) |> ignore
      true
    } catch {
      _ => false
    }
    if accepted {
      fail("`\{source}` should not tokenize")
    }
  }
}
