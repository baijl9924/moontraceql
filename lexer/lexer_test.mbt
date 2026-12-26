///|
test "tokenize basic spanset with durations and regex" {
  let q =
    #|{ resource.service.name = "api-gateway" && duration > 250ms && name =~ `^/v[12]/.*` }
  let toks = @lexer.tokenize(q)
  assert_eq(toks[0].kind, LBrace)
  assert_eq(toks[1].kind, Ident("resource"))
  assert_eq(toks[2].kind, Dot)
  assert_eq(toks[3].kind, Ident("service"))
  assert_eq(toks[4].kind, Dot)
  assert_eq(toks[5].kind, Ident("name"))
  assert_eq(toks[6].kind, Eq)
  assert_eq(toks[7].kind, StringLit("api-gateway"))
  assert_eq(toks[8].kind, And)
  assert_eq(toks[9].kind, Ident("duration"))
  assert_eq(toks[10].kind, Gt)
  assert_eq(toks[11].kind, DurationLit(250_000_000L))
  assert_eq(toks[12].kind, And)
  assert_eq(toks[13].kind, Ident("name"))
  assert_eq(toks[14].kind, RegexEq)
  assert_eq(toks[15].kind, StringLit("^/v[12]/.*"))
  assert_eq(toks[16].kind, RBrace)
  assert_eq(toks[17].kind, Eof)
}

///|
test "tokenize compound durations, hex, floats, and intrinsics with colons" {
  let toks = @lexer.tokenize("1m30s 1.5s 500ns 200us 0xff 2.5e-2 event:name")
  assert_eq(toks[0].kind, DurationLit(90_000_000_000L))
  assert_eq(toks[1].kind, DurationLit(1_500_000_000L))
  assert_eq(toks[2].kind, DurationLit(500L))
  assert_eq(toks[3].kind, DurationLit(200_000L))
  assert_eq(toks[4].kind, IntLit(255L))
  assert_eq(toks[5].kind, FloatLit(0.025))
  assert_eq(toks[6].kind, Ident("event:name"))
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
