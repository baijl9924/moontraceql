///|
/// Errors raised during TraceQL lexing or parsing, with formatted source diagnostics.
#derive(Eq, Debug)
pub(all) suberror ParseError {
  LexFailure(@lexer.LexError, String)
  SyntaxError(String, @lexer.SourceSpan, String)
}

///|
pub impl Show for ParseError with fn output(self, logger) {
  match self {
    LexFailure(err, src) => {
      let span = match err {
        UnexpectedChar(_, sp)
        | UnterminatedString(sp)
        | UnterminatedComment(sp)
        | InvalidNumber(_, sp)
        | InvalidDuration(_, sp)
        | InvalidEscape(_, sp) => sp
      }
      logger.write_string(
        @lexer.format_diagnostic(src, span, Show::to_string(err)),
      )
    }
    SyntaxError(msg, span, src) =>
      logger.write_string(@lexer.format_diagnostic(src, span, msg))
  }
}

///|
priv struct Parser {
  source : String
  tokens : Array[@lexer.Token]
  mut pos : Int32
}

///|
fn Parser::new(source : String, tokens : Array[@lexer.Token]) -> Parser {
  { source, tokens, pos: 0, }
}

///|
fn Parser::peek(self : Parser) -> @lexer.Token {
  if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
fn Parser::advance(self : Parser) -> @lexer.Token {
  let tok = self.peek()
  if self.pos < self.tokens.length() - 1 {
    self.pos = self.pos + 1
  }
  tok
}

///|
fn Parser::error_at(
  self : Parser,
  span : @lexer.SourceSpan,
  msg : String,
) -> ParseError {
  SyntaxError(msg, span, self.source)
}

///|
fn Parser::expect(
  self : Parser,
  expected : @lexer.TokenKind,
  label : String,
) -> @lexer.Token raise ParseError {
  let tok = self.peek()
  if tok.kind == expected {
    self.advance()
  } else {
    raise self.error_at(tok.span, "Expected \{label}")
  }
}

///|
fn resolve_intrinsic(name : String) -> @ast.Intrinsic? {
  match name {
    "duration" | "span:duration" => Some(Duration)
    "name" | "span:name" => Some(Name)
    "status" | "span:status" => Some(Status)
    "statusMessage" | "span:statusMessage" => Some(StatusMessage)
    "kind" | "span:kind" => Some(Kind)
    "span:id" => Some(SpanId)
    "span:parentID" => Some(ParentId)
    "trace:id" => Some(TraceId)
    "rootName" | "trace:rootName" => Some(RootName)
    "rootServiceName" | "trace:rootService" => Some(RootServiceName)
    "traceDuration" | "trace:duration" => Some(TraceDuration)
    "nestedSetLeft" => Some(NestedSetLeft)
    "nestedSetRight" => Some(NestedSetRight)
    "nestedSetParent" => Some(NestedSetParent)
    "childCount" => Some(ChildCount)
    "parent" => Some(Parent)
    "event:name" => Some(EventName)
    "event:timeSinceStart" => Some(EventTimeSinceStart)
    "link:traceID" => Some(LinkTraceId)
    "link:spanID" => Some(LinkSpanId)
    "instrumentation:name" => Some(InstrumentationName)
    "instrumentation:version" => Some(InstrumentationVersion)
    _ => None
  }
}

///|
fn resolve_scope(name : String) -> @ast.AttrScope? {
  match name {
    "span" => Some(Span)
    "resource" => Some(Resource)
    "event" => Some(Event)
    "link" => Some(Link)
    "instrumentation" => Some(Instrumentation)
    _ => None
  }
}

///|
/// Consumes the attribute name the lexer attached to a scope dot.
fn Parser::expect_attr_name(self : Parser) -> String raise ParseError {
  let tok = self.peek()
  match tok.kind {
    AttrName(name) => {
      ignore(self.advance())
      name
    }
    _ => raise self.error_at(tok.span, "Expected attribute name after `.`")
  }
}

///|
/// Parses what follows `parent.`: a scoped attribute (`parent.span.x`), an
/// intrinsic (`parent.duration`) or an unscoped attribute (`parent.x`).
fn Parser::parse_parent_member(
  self : Parser,
) -> @ast.AttributeRef raise ParseError {
  let tok = self.peek()
  match tok.kind {
    AttrName(name) => {
      ignore(self.advance())
      ParentAttr(name)
    }
    Dot => {
      ignore(self.advance())
      ParentScopedAttr(Unscoped, self.expect_attr_name())
    }
    Ident(word) => {
      ignore(self.advance())
      match resolve_scope(word) {
        Some(scope) => {
          ignore(self.expect(Dot, "`.` after `parent.\{word}`"))
          ParentScopedAttr(scope, self.expect_attr_name())
        }
        None =>
          match resolve_intrinsic(word) {
            Some(intr) => ParentIntrinsic(intr, word)
            None => raise self.error_at(tok.span, "Unknown intrinsic `\{word}`")
          }
      }
    }
    _ =>
      raise self.error_at(
        tok.span,
        "Expected attribute or intrinsic after `parent.`",
      )
  }
}

///|
/// Parses an attribute reference: `.attr`, `span.a.b`, `resource.service.name`,
/// `parent.duration`, or an intrinsic such as `duration` or `span:duration`.
fn Parser::parse_attr_ref(self : Parser) -> @ast.AttributeRef raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Dot => {
      ignore(self.advance())
      ScopedAttr(Unscoped, self.expect_attr_name())
    }
    Ident(head) => {
      ignore(self.advance())
      // The dot must touch the scope: `span .a` is two tokens, not a path.
      let dotted = self.peek().kind == Dot &&
        self.peek().span.start == tok.span.end
      if dotted && head == "parent" {
        ignore(self.advance())
        return self.parse_parent_member()
      }
      match resolve_scope(head) {
        Some(scope) if dotted => {
          ignore(self.advance())
          ScopedAttr(scope, self.expect_attr_name())
        }
        _ =>
          match resolve_intrinsic(head) {
            Some(intr) => IntrinsicRef(intr)
            None =>
              raise self.error_at(
                tok.span,
                "Unknown intrinsic or unscoped identifier `\{head}` (prefix custom attributes with `.`, `span.`, or `resource.`)",
              )
          }
      }
    }
    _ => raise self.error_at(tok.span, "Expected attribute or intrinsic")
  }
}

///|
fn is_aggregate_keyword(word : String) -> Bool {
  word == "count" ||
  word == "avg" ||
  word == "min" ||
  word == "max" ||
  word == "sum"
}

///|
fn is_metrics_first_stage_keyword(word : String) -> Bool {
  word == "rate" ||
  word == "count_over_time" ||
  word == "avg_over_time" ||
  word == "min_over_time" ||
  word == "max_over_time" ||
  word == "sum_over_time" ||
  word == "quantile_over_time" ||
  word == "histogram_over_time" ||
  word == "compare"
}

///|
fn is_metrics_second_stage_keyword(word : String) -> Bool {
  word == "topk" || word == "bottomk"
}

///|
/// Index of the token that closes the parenthesis or brace opened at `open`.
fn Parser::matching_close(self : Parser, open : Int32) -> Int32 {
  let mut depth = 0
  for i = open; i < self.tokens.length(); i = i + 1 {
    match self.tokens[i].kind {
      LParen | LBrace => depth = depth + 1
      RParen | RBrace => {
        depth = depth - 1
        if depth == 0 {
          return i
        }
      }
      _ => ()
    }
  }
  self.tokens.length() - 1
}

///|
/// Decides whether the parenthesis at `open` wraps a pipeline (`({} | count() > 1)`,
/// `(by(name))`) rather than a plain spanset expression (`({} >> {})`). The two
/// forms cannot be mixed in one expression, so the leading operand settles it.
fn Parser::paren_wraps_pipeline(self : Parser, open : Int32) -> Bool {
  let close = self.matching_close(open)
  match self.tokens[open + 1].kind {
    LBrace => ()
    LParen => if self.paren_wraps_pipeline(open + 1) { return true }
    _ => return true
  }
  let mut i = open + 1
  while i < close {
    match self.tokens[i].kind {
      Pipe => return true
      LParen | LBrace => i = self.matching_close(i) + 1
      _ => i = i + 1
    }
  }
  false
}

///|
/// Kind of the first token behind any opening parentheses.
fn Parser::first_token_inside_parens(self : Parser) -> @lexer.TokenKind {
  let mut i = self.pos
  while i < self.tokens.length() - 1 && self.tokens[i].kind == LParen {
    i = i + 1
  }
  self.tokens[i].kind
}

///|
/// Reserved words cannot name a query hint.
fn is_reserved_word(word : String) -> Bool {
  match word {
    "by" | "coalesce" | "select" | "with" | "ok" | "error" | "unset" => true
    "unspecified"
    | "internal"
    | "server"
    | "client"
    | "producer"
    | "consumer" => true
    _ =>
      is_aggregate_keyword(word) ||
      is_metrics_first_stage_keyword(word) ||
      is_metrics_second_stage_keyword(word) ||
      !(resolve_intrinsic(word) is None)
  }
}

///|
const MAX_NESTING : Int32 = 256

///|
const MAX_OPERATORS : Int32 = 1000

///|
/// Refuses queries whose syntax tree would be too deep to walk by recursion:
/// every bracket and every operator can add a level.
fn check_size(
  tokens : Array[@lexer.Token],
  source : String,
) -> Unit raise ParseError {
  let mut nesting = 0
  let mut operators = 0
  for token in tokens {
    match token.kind {
      LParen | LBrace => nesting = nesting + 1
      RParen | RBrace => nesting = nesting - 1
      Comma
      | Dot
      | Pipe
      | Ident(_)
      | AttrName(_)
      | StringLit(_)
      | IntLit(_)
      | FloatLit(_)
      | DurationLit(_)
      | BoolLit(_)
      | NilLit
      | Eof => ()
      _ => operators = operators + 1
    }
    if nesting > MAX_NESTING {
      raise SyntaxError(
        "The query nests deeper than \{MAX_NESTING} brackets",
        token.span,
        source,
      )
    }
    if operators > MAX_OPERATORS {
      raise SyntaxError(
        "The query has more than \{MAX_OPERATORS} operators",
        token.span,
        source,
      )
    }
  }
}

///|
/// Parses a complete TraceQL query string (Grafana Tempo v2.9.5 grammar) into an AST.
pub fn parse(input : String) -> @ast.Query raise ParseError {
  let tokens = @lexer.tokenize(input) catch {
    err => raise LexFailure(err, input)
  }
  check_size(tokens, input)
  let p = Parser::new(input, tokens)
  let start_span = p.peek().span
  let mut has_implicit_root = false
  let mut can_continue = true
  let mut spanset : @ast.SpansetExpr = Selector(Empty, start_span)
  let pipeline : Array[@ast.PipelineStage] = []

  match p.peek().kind {
    LBrace => spanset = p.parse_spanset_logic()
    LParen if !p.paren_wraps_pipeline(p.pos) =>
      spanset = p.parse_spanset_logic()
    LParen => {
      // `({...} | ...) >> ({...} | ...)`, or a parenthesized scalar filter
      let saved = p.pos
      let as_pipelines : Result[@ast.SpansetExpr, ParseError] = Ok(
        p.parse_pipeline_logic(),
      ) catch {
        e => Err(e)
      }
      match as_pipelines {
        Ok(expr) if p.peek().kind == Eof || p.peek().kind == Ident("with") => {
          spanset = expr
          can_continue = false
        }
        _ => {
          p.pos = saved
          let filter = p.parse_scalar_filter_or_pipeline_scalar() catch {
            err =>
              match as_pipelines {
                Err(first) => raise first
                Ok(_) => raise err
              }
          }
          has_implicit_root = true
          pipeline.push(filter)
        }
      }
    }
    Ident("coalesce") =>
      raise p.error_at(
        start_span, "Pipeline cannot start with `coalesce()`; provide a spanset selector first",
      )
    _ => {
      has_implicit_root = true
      pipeline.push(p.parse_non_metrics_stage())
    }
  }

  let mut saw_metrics_first = false
  let mut saw_metrics_second = false
  while can_continue && p.peek().kind == Pipe {
    ignore(p.advance())
    let stage_tok = p.peek()
    match stage_tok.kind {
      Ident(w) if is_metrics_first_stage_keyword(w) => {
        // A second metrics function still parses so the linter can report E005
        saw_metrics_first = true
        pipeline.push(p.parse_metrics_first_stage())
      }
      Ident(w) if is_metrics_second_stage_keyword(w) =>
        if !saw_metrics_first {
          raise p.error_at(
            stage_tok.span,
            "`\{w}()` requires a preceding TraceQL metrics stage (e.g. `rate()`, `avg_over_time()`)",
          )
        } else if saw_metrics_second {
          raise p.error_at(
            stage_tok.span,
            "Only one second-stage metrics function (`topk` / `bottomk`) is allowed",
          )
        } else {
          saw_metrics_second = true
          pipeline.push(p.parse_metrics_second_stage())
        }
      _ => pipeline.push(p.parse_non_metrics_stage())
    }
  }

  let hints : Array[@ast.QueryHint] = []
  while p.peek().kind == Ident("with") {
    p.parse_hints_into(hints)
  }

  let trailing = p.peek()
  if trailing.kind != Eof {
    raise p.error_at(
      trailing.span,
      "Unexpected trailing token in TraceQL query",
    )
  }
  { spanset, has_implicit_root, pipeline, hints, source: input, }
}

///|
fn Parser::parse_hints_into(
  self : Parser,
  out : Array[@ast.QueryHint],
) -> Unit raise ParseError {
  ignore(self.expect(Ident("with"), "`with`"))
  ignore(self.expect(LParen, "`(` after `with`"))
  while true {
    let name_tok = self.peek()
    let name = match name_tok.kind {
      Ident(s) if !is_reserved_word(s) && !s.contains(":") => {
        ignore(self.advance())
        s
      }
      _ => raise self.error_at(name_tok.span, "Expected hint identifier")
    }
    ignore(self.expect(Eq, "`=` after hint name `\{name}`"))
    let val = self.parse_hint_static()
    out.push({ name, value: val, span: name_tok.span, })
    if self.peek().kind == Comma {
      ignore(self.advance())
    } else {
      break
    }
  }
  ignore(self.expect(RParen, "`)` after `with (...)` hints"))
}

///|
fn Parser::parse_hint_static(
  self : Parser,
) -> @model.AttrValue raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Ident("ok") => {
      ignore(self.advance())
      Status(Ok)
    }
    Ident("error") => {
      ignore(self.advance())
      Status(Error)
    }
    Ident("unset") => {
      ignore(self.advance())
      Status(Unset)
    }
    Ident("server") => {
      ignore(self.advance())
      Kind(Server)
    }
    Ident("client") => {
      ignore(self.advance())
      Kind(Client)
    }
    Ident("internal") => {
      ignore(self.advance())
      Kind(Internal)
    }
    Ident("producer") => {
      ignore(self.advance())
      Kind(Producer)
    }
    Ident("consumer") => {
      ignore(self.advance())
      Kind(Consumer)
    }
    Ident("unspecified") => {
      ignore(self.advance())
      Kind(Unspecified)
    }
    Minus => raise self.error_at(tok.span, "Hint values cannot be negative")
    _ => self.parse_literal_value()
  }
}

///|
/// Parses spanset logical `&&` and `||` at equal precedence, left-associatively
/// (matching the TraceQL `%left AND OR` grammar).
fn Parser::parse_spanset_logic(
  self : Parser,
) -> @ast.SpansetExpr raise ParseError {
  self.parse_logic_of(false)
}

///|
/// Same operators, but every operand is a parenthesized pipeline.
fn Parser::parse_pipeline_logic(
  self : Parser,
) -> @ast.SpansetExpr raise ParseError {
  self.parse_logic_of(true)
}

///|
fn Parser::parse_logic_of(
  self : Parser,
  pipelines : Bool,
) -> @ast.SpansetExpr raise ParseError {
  let mut left = self.parse_structural_of(pipelines)
  while true {
    let op : @ast.StructuralOp = match self.peek().kind {
      And => Union
      Or => Or
      _ => break
    }
    let op_tok = self.advance()
    let right = self.parse_structural_of(pipelines)
    left = BinarySpanset(op, left, right, op_tok.span)
  }
  left
}

///|
fn token_to_structural_op(kind : @lexer.TokenKind) -> @ast.StructuralOp? {
  match kind {
    ShiftRight => Some(Descendant)
    Gt => Some(Child)
    ShiftLeft => Some(Ancestor)
    Lt => Some(Parent)
    Tilde => Some(Sibling)
    BangShiftRight => Some(NotDescendant)
    BangGt => Some(NotChild)
    BangShiftLeft => Some(NotAncestor)
    BangLt => Some(NotParent)
    BangTilde => Some(NotSibling)
    AmpShiftRight => Some(UnionDescendant)
    AmpGt => Some(UnionChild)
    AmpShiftLeft => Some(UnionAncestor)
    AmpLt => Some(UnionParent)
    AmpTilde => Some(UnionSibling)
    _ => None
  }
}

///|
fn Parser::parse_structural_of(
  self : Parser,
  pipelines : Bool,
) -> @ast.SpansetExpr raise ParseError {
  let mut left = self.parse_spanset_operand(pipelines)
  while true {
    match token_to_structural_op(self.peek().kind) {
      Some(op) => {
        let op_tok = self.advance()
        let right = self.parse_spanset_operand(pipelines)
        left = BinarySpanset(op, left, right, op_tok.span)
      }
      None => break
    }
  }
  left
}

///|
fn Parser::parse_spanset_operand(
  self : Parser,
  pipelines : Bool,
) -> @ast.SpansetExpr raise ParseError {
  if pipelines {
    self.parse_wrapped_pipeline()
  } else {
    self.parse_spanset_primary()
  }
}

///|
fn Parser::parse_spanset_filter(
  self : Parser,
) -> (@ast.FieldExpr, @lexer.SourceSpan) raise ParseError {
  let open = self.expect(LBrace, "`{` to open spanset selector")
  if self.peek().kind == RBrace {
    let close = self.advance()
    let span = @lexer.SourceSpan::new(
      open.span.start,
      close.span.end,
      open.span.line,
      open.span.col,
    )
    (Empty, span)
  } else {
    let expr = self.parse_field_logic()
    let close = self.expect(RBrace, "`}` to close spanset selector")
    let span = @lexer.SourceSpan::new(
      open.span.start,
      close.span.end,
      open.span.line,
      open.span.col,
    )
    (expr, span)
  }
}

///|
fn Parser::parse_spanset_primary(
  self : Parser,
) -> @ast.SpansetExpr raise ParseError {
  let tok = self.peek()
  match tok.kind {
    LBrace => {
      let (expr, span) = self.parse_spanset_filter()
      Selector(expr, span)
    }
    LParen => {
      ignore(self.advance())
      let inner = self.parse_spanset_logic()
      ignore(self.expect(RParen, "`)` to close grouped spanset expression"))
      inner
    }
    _ =>
      raise self.error_at(
        tok.span,
        "Expected `{ ... }` spanset selector or `(`",
      )
  }
}

///|
/// Parses `( <pipeline> )` or a parenthesized combination of such pipelines.
fn Parser::parse_wrapped_pipeline(
  self : Parser,
) -> @ast.SpansetExpr raise ParseError {
  let open = self.expect(LParen, "`(` to open a spanset pipeline")
  if self.peek().kind == LParen && self.paren_wraps_pipeline(self.pos) {
    let saved = self.pos
    let nested : Result[@ast.SpansetExpr, ParseError] = Ok(
      self.parse_pipeline_logic(),
    ) catch {
      e => Err(e)
    }
    match nested {
      Ok(expr) if self.peek().kind == RParen => {
        ignore(self.advance())
        return expr
      }
      _ => self.pos = saved
    }
  }
  let stages : Array[@ast.PipelineStage] = []
  match self.peek().kind {
    LBrace => stages.push(SpansetStage(self.parse_spanset_logic(), open.span))
    Ident("coalesce") =>
      raise self.error_at(
        self.peek().span,
        "Pipeline cannot start with `coalesce()`",
      )
    _ => stages.push(self.parse_non_metrics_stage())
  }
  while self.peek().kind == Pipe {
    ignore(self.advance())
    stages.push(self.parse_non_metrics_stage())
  }
  let close = self.expect(RParen, "`)` to close grouped spanset pipeline")
  let span = @lexer.SourceSpan::new(
    open.span.start,
    close.span.end,
    open.span.line,
    open.span.col,
  )
  PipelineExpr(stages, span)
}

///|
/// Parses field logical `&&` and `||` at equal precedence, left-associatively
/// (matching the TraceQL `%left AND OR` grammar).
fn Parser::parse_field_logic(self : Parser) -> @ast.FieldExpr raise ParseError {
  let mut left = self.parse_field_cmp()
  while true {
    match self.peek().kind {
      And => {
        ignore(self.advance())
        let right = self.parse_field_cmp()
        left = Binary(And, left, right)
      }
      Or => {
        ignore(self.advance())
        let right = self.parse_field_cmp()
        left = Binary(Or, left, right)
      }
      _ => break
    }
  }
  left
}

///|
fn token_to_cmp_op(kind : @lexer.TokenKind) -> @ast.BinaryOp? {
  match kind {
    Eq => Some(Eq)
    NotEq => Some(NotEq)
    RegexEq => Some(RegexEq)
    BangTilde => Some(NotRegexEq)
    Lt => Some(Lt)
    LtEq => Some(LtEq)
    Gt => Some(Gt)
    GtEq => Some(GtEq)
    _ => None
  }
}

///|
/// Parses the left operand of a comparison chain. `nil` may only open one as
/// `nil != x`, `nil = nil` or `nil != nil`; the first form reads as `x != nil`.
fn Parser::parse_cmp_head(self : Parser) -> @ast.FieldExpr raise ParseError {
  if self.peek().kind != NilLit {
    return self.parse_field_add()
  }
  let nil_tok = self.advance()
  let op_tok = self.advance()
  let next_is_nil = self.peek().kind == NilLit
  match op_tok.kind {
    Eq if next_is_nil => {
      ignore(self.advance())
      Binary(Eq, Literal(Nil), Literal(Nil))
    }
    NotEq =>
      if next_is_nil {
        ignore(self.advance())
        Binary(NotEq, Literal(Nil), Literal(Nil))
      } else {
        Binary(NotEq, self.parse_field_add(), Literal(Nil))
      }
    _ =>
      raise self.error_at(
        nil_tok.span,
        "`nil` is only allowed in existence checks (use `!= nil`)",
      )
  }
}

///|
fn Parser::parse_field_cmp(self : Parser) -> @ast.FieldExpr raise ParseError {
  let mut left = self.parse_cmp_head()
  while true {
    let op = match token_to_cmp_op(self.peek().kind) {
      Some(op) => op
      None => break
    }
    ignore(self.advance())
    if self.peek().kind == NilLit {
      if op != NotEq {
        raise self.error_at(
          self.peek().span,
          "`nil` cannot be used with `\{@ast.format_binary_op(op)}` (use `!= nil` or `!(.attr != nil)`)",
        )
      }
      ignore(self.advance())
      left = Binary(NotEq, left, Literal(Nil))
    } else {
      left = Binary(op, left, self.parse_field_add())
    }
  }
  left
}

///|
fn Parser::parse_field_add(self : Parser) -> @ast.FieldExpr raise ParseError {
  let mut left = self.parse_field_mul()
  while true {
    match self.peek().kind {
      Plus => {
        ignore(self.advance())
        left = Binary(Add, left, self.parse_field_mul())
      }
      Minus => {
        ignore(self.advance())
        left = Binary(Sub, left, self.parse_field_mul())
      }
      _ => break
    }
  }
  left
}

///|
fn Parser::parse_field_mul(self : Parser) -> @ast.FieldExpr raise ParseError {
  let mut left = self.parse_field_factor()
  while true {
    match self.peek().kind {
      Star => {
        ignore(self.advance())
        left = Binary(Mul, left, self.parse_field_factor())
      }
      Slash => {
        ignore(self.advance())
        left = Binary(Div, left, self.parse_field_factor())
      }
      Percent => {
        ignore(self.advance())
        left = Binary(Mod, left, self.parse_field_factor())
      }
      _ => break
    }
  }
  left
}

///|
/// Parses an operand of `*`, `/` or `%`. A sign or `!` takes the whole product
/// that follows it: `-2 * .n` is `-(2 * .n)`, while `-2 + .n` is `(-2) + .n`.
fn Parser::parse_field_factor(self : Parser) -> @ast.FieldExpr raise ParseError {
  match self.peek().kind {
    Bang => {
      ignore(self.advance())
      Unary(Not, self.parse_field_mul())
    }
    Minus => {
      ignore(self.advance())
      Unary(Neg, self.parse_field_mul())
    }
    _ => {
      let base = self.parse_field_primary()
      if self.peek().kind == Caret {
        ignore(self.advance())
        Binary(Pow, base, self.parse_field_factor())
      } else {
        base
      }
    }
  }
}

///|
fn Parser::parse_field_primary(
  self : Parser,
) -> @ast.FieldExpr raise ParseError {
  let tok = self.peek()
  match tok.kind {
    StringLit(s) => {
      ignore(self.advance())
      Literal(Str(s))
    }
    IntLit(i) => {
      ignore(self.advance())
      Literal(Int(i))
    }
    FloatLit(f) => {
      ignore(self.advance())
      Literal(Float(f))
    }
    DurationLit(ns) => {
      ignore(self.advance())
      Literal(Duration(ns))
    }
    BoolLit(b) => {
      ignore(self.advance())
      Literal(Bool(b))
    }
    LParen => {
      ignore(self.advance())
      let inner = self.parse_field_logic()
      ignore(self.expect(RParen, "`)` to close parenthesized expression"))
      inner
    }
    Ident(word) =>
      match word {
        "ok" => {
          ignore(self.advance())
          Literal(Status(Ok))
        }
        "error" => {
          ignore(self.advance())
          Literal(Status(Error))
        }
        "unset" => {
          ignore(self.advance())
          Literal(Status(Unset))
        }
        "server" => {
          ignore(self.advance())
          Literal(Kind(Server))
        }
        "client" => {
          ignore(self.advance())
          Literal(Kind(Client))
        }
        "internal" => {
          ignore(self.advance())
          Literal(Kind(Internal))
        }
        "producer" => {
          ignore(self.advance())
          Literal(Kind(Producer))
        }
        "consumer" => {
          ignore(self.advance())
          Literal(Kind(Consumer))
        }
        "unspecified" => {
          ignore(self.advance())
          Literal(Kind(Unspecified))
        }
        _ => Attr(self.parse_attr_ref())
      }
    Dot => Attr(self.parse_attr_ref())
    _ =>
      raise self.error_at(tok.span, "Expected field expression inside `{...}`")
  }
}

///|
fn Parser::parse_literal_value(
  self : Parser,
) -> @model.AttrValue raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Minus => {
      ignore(self.advance())
      let next = self.peek()
      match next.kind {
        IntLit(i) => {
          ignore(self.advance())
          Int(-i)
        }
        FloatLit(f) => {
          ignore(self.advance())
          Float(-f)
        }
        DurationLit(ns) => {
          ignore(self.advance())
          Duration(-ns)
        }
        _ =>
          raise self.error_at(
            next.span,
            "Expected number or duration after `-`",
          )
      }
    }
    IntLit(i) => {
      ignore(self.advance())
      Int(i)
    }
    FloatLit(f) => {
      ignore(self.advance())
      Float(f)
    }
    DurationLit(ns) => {
      ignore(self.advance())
      Duration(ns)
    }
    StringLit(s) => {
      ignore(self.advance())
      Str(s)
    }
    BoolLit(b) => {
      ignore(self.advance())
      Bool(b)
    }
    _ => raise self.error_at(tok.span, "Expected literal value")
  }
}

///|
fn Parser::parse_aggregate_call(
  self : Parser,
) -> (@ast.AggregateFunc, @ast.FieldExpr?) raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Ident("count") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `count`"))
      ignore(self.expect(RParen, "`)` after `count(`"))
      (Count, None)
    }
    Ident("avg") | Ident("min") | Ident("max") | Ident("sum") => {
      let fn_name = match tok.kind {
        Ident(s) => s
        _ => ""
      }
      ignore(self.advance())
      let func : @ast.AggregateFunc = match fn_name {
        "avg" => Avg
        "min" => Min
        "max" => Max
        _ => Sum
      }
      ignore(self.expect(LParen, "`(` after `\{fn_name}`"))
      let expr = self.parse_field_logic()
      ignore(self.expect(RParen, "`)` after `\{fn_name}(...)`"))
      (func, Some(expr))
    }
    _ =>
      raise self.error_at(
        tok.span,
        "Expected aggregate function (`count`, `avg`, `min`, `max`, `sum`)",
      )
  }
}

///|
fn Parser::parse_scalar_add(
  self : Parser,
  allow_pipeline : Bool,
) -> @ast.ScalarExpr raise ParseError {
  let mut left = self.parse_scalar_mul(allow_pipeline)
  while true {
    match self.peek().kind {
      Plus => {
        ignore(self.advance())
        left = ScalarBinary(Add, left, self.parse_scalar_mul(allow_pipeline))
      }
      Minus => {
        ignore(self.advance())
        left = ScalarBinary(Sub, left, self.parse_scalar_mul(allow_pipeline))
      }
      _ => break
    }
  }
  left
}

///|
fn Parser::parse_scalar_mul(
  self : Parser,
  allow_pipeline : Bool,
) -> @ast.ScalarExpr raise ParseError {
  let mut left = self.parse_scalar_pow(allow_pipeline)
  while true {
    match self.peek().kind {
      Star => {
        ignore(self.advance())
        left = ScalarBinary(Mul, left, self.parse_scalar_pow(allow_pipeline))
      }
      Slash => {
        ignore(self.advance())
        left = ScalarBinary(Div, left, self.parse_scalar_pow(allow_pipeline))
      }
      Percent => {
        ignore(self.advance())
        left = ScalarBinary(Mod, left, self.parse_scalar_pow(allow_pipeline))
      }
      _ => break
    }
  }
  left
}

///|
fn Parser::parse_scalar_pow(
  self : Parser,
  allow_pipeline : Bool,
) -> @ast.ScalarExpr raise ParseError {
  let base = self.parse_scalar_primary(allow_pipeline)
  if self.peek().kind == Caret {
    ignore(self.advance())
    let exp = self.parse_scalar_pow(allow_pipeline)
    ScalarBinary(Pow, base, exp)
  } else {
    base
  }
}

///|
/// Parses a parenthesized scalar pipeline `(<spansetPipeline> | <aggregate>)`.
fn Parser::parse_wrapped_scalar_pipeline(
  self : Parser,
) -> @ast.ScalarExpr raise ParseError {
  let open = self.expect(LParen, "`(` to open scalar pipeline")
  let stages : Array[@ast.PipelineStage] = []
  match self.peek().kind {
    Ident("select") | Ident("by") => stages.push(self.parse_non_metrics_stage())
    Ident(w) if is_aggregate_keyword(w) =>
      stages.push(self.parse_scalar_filter_stage())
    IntLit(_) | FloatLit(_) | DurationLit(_) | Minus =>
      stages.push(self.parse_scalar_filter_stage())
    _ => {
      let sp = self.parse_spanset_logic()
      stages.push(SpansetStage(sp, open.span))
    }
  }
  let mut final_agg : (@ast.AggregateFunc, @ast.FieldExpr?)? = None
  while self.peek().kind == Pipe {
    ignore(self.advance())
    // Check whether this stage is the terminal bare aggregate before `)`
    let saved = self.pos
    let is_bare_agg = match self.peek().kind {
      Ident(w) if is_aggregate_keyword(w) => {
        let agg_res : Result[(@ast.AggregateFunc, @ast.FieldExpr?), ParseError] = Ok(
          self.parse_aggregate_call(),
        ) catch {
          e => Err(e)
        }
        match agg_res {
          Ok(agg) if self.peek().kind == RParen => {
            final_agg = Some(agg)
            true
          }
          _ => {
            self.pos = saved
            false
          }
        }
      }
      _ => false
    }
    if is_bare_agg {
      break
    } else {
      stages.push(self.parse_non_metrics_stage())
    }
  }
  let close = self.expect(RParen, "`)` to close scalar pipeline")
  match final_agg {
    Some((func, expr_opt)) => {
      let span = @lexer.SourceSpan::new(
        open.span.start,
        close.span.end,
        open.span.line,
        open.span.col,
      )
      ScalarPipeline(stages, func, expr_opt, span)
    }
    None =>
      raise self.error_at(
        open.span,
        "Scalar pipeline must terminate with an aggregate (e.g. `({ ... } | count())`)",
      )
  }
}

///|
fn Parser::parse_scalar_primary(
  self : Parser,
  allow_pipeline : Bool,
) -> @ast.ScalarExpr raise ParseError {
  let tok = self.peek()
  match tok.kind {
    LParen =>
      if allow_pipeline {
        let saved = self.pos
        let as_pipe : Result[@ast.ScalarExpr, ParseError] = Ok(
          self.parse_wrapped_scalar_pipeline(),
        ) catch {
          e => Err(e)
        }
        match as_pipe {
          Ok(v) => v
          Err(_) => {
            self.pos = saved
            ignore(self.advance())
            let inner = self.parse_scalar_add(true)
            ignore(
              self.expect(
                RParen,
                "`)` to close parenthesized scalar expression",
              ),
            )
            inner
          }
        }
      } else {
        ignore(self.advance())
        let inner = self.parse_scalar_add(false)
        ignore(
          self.expect(RParen, "`)` to close parenthesized scalar expression"),
        )
        inner
      }
    Ident(w) if !allow_pipeline && is_aggregate_keyword(w) => {
      let (func, expr_opt) = self.parse_aggregate_call()
      AggregateExpr(func, expr_opt)
    }
    IntLit(_) | FloatLit(_) | DurationLit(_) | Minus if !allow_pipeline =>
      ScalarLiteral(self.parse_literal_value())
    _ =>
      if allow_pipeline {
        raise self.error_at(
          tok.span,
          "Expected parenthesized scalar pipeline expression",
        )
      } else {
        raise self.error_at(tok.span, "Expected aggregate or numeric scalar")
      }
  }
}

///|
fn Parser::parse_scalar_filter_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let start_span = self.peek().span
  let lhs = self.parse_scalar_add(false)
  let cmp = self.parse_agg_cmp_op()
  let rhs = self.parse_scalar_add(false)
  ScalarFilter(cmp, lhs, rhs, start_span)
}

///|
/// Parses a filter whose left side starts with `(`: either a grouped scalar
/// (`(count()) > 1`) or a scalar pipeline (`({} | count()) > 1`).
fn Parser::parse_scalar_filter_or_pipeline_scalar(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  if self.first_token_inside_parens() == LBrace {
    self.parse_scalar_pipeline_filter_stage()
  } else {
    self.parse_scalar_filter_stage()
  }
}

///|
fn Parser::parse_scalar_pipeline_filter_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let start_span = self.peek().span
  let lhs = self.parse_scalar_add(true)
  let cmp = self.parse_agg_cmp_op()
  let rhs = match self.peek().kind {
    LParen => self.parse_scalar_add(true)
    _ => ScalarLiteral(self.parse_literal_value())
  }
  ScalarFilter(cmp, lhs, rhs, start_span)
}

///|
fn Parser::parse_optional_by_clause(
  self : Parser,
) -> Array[@ast.AttributeRef] raise ParseError {
  let attrs : Array[@ast.AttributeRef] = []
  match self.peek().kind {
    Ident("by") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `by`"))
      if self.peek().kind == RParen {
        raise self.error_at(
          self.peek().span,
          "`by(...)` requires at least one attribute",
        )
      }
      attrs.push(self.parse_attr_ref())
      while self.peek().kind == Comma {
        ignore(self.advance())
        attrs.push(self.parse_attr_ref())
      }
      ignore(self.expect(RParen, "`)` after `by(...)` attribute list"))
    }
    _ => ()
  }
  attrs
}

///|
fn Parser::parse_non_metrics_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let tok = self.peek()
  match tok.kind {
    LParen if self.first_token_inside_parens() != LBrace =>
      self.parse_scalar_filter_stage()
    LBrace | LParen => {
      let expr = self.parse_spanset_logic()
      SpansetStage(expr, tok.span)
    }
    Ident("select") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `select`"))
      if self.peek().kind == RParen {
        raise self.error_at(
          self.peek().span,
          "`select(...)` requires at least one attribute",
        )
      }
      let attrs : Array[@ast.AttributeRef] = []
      attrs.push(self.parse_attr_ref())
      while self.peek().kind == Comma {
        ignore(self.advance())
        attrs.push(self.parse_attr_ref())
      }
      let close = self.expect(RParen, "`)` after `select(...)`")
      let span = @lexer.SourceSpan::new(
        tok.span.start,
        close.span.end,
        tok.span.line,
        tok.span.col,
      )
      Select(attrs, span)
    }
    Ident("coalesce") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `coalesce`"))
      let close = self.expect(RParen, "`)` after `coalesce(`")
      let span = @lexer.SourceSpan::new(
        tok.span.start,
        close.span.end,
        tok.span.line,
        tok.span.col,
      )
      Coalesce(span)
    }
    Ident("by") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `by`"))
      if self.peek().kind == RParen {
        raise self.error_at(
          self.peek().span,
          "`by(...)` requires a field expression",
        )
      }
      let expr = self.parse_field_logic()
      let close = self.expect(RParen, "`)` after `by(...)`")
      let span = @lexer.SourceSpan::new(
        tok.span.start,
        close.span.end,
        tok.span.line,
        tok.span.col,
      )
      By(expr, span)
    }
    Ident(w) if is_aggregate_keyword(w) => self.parse_scalar_filter_stage()
    IntLit(_) | FloatLit(_) | DurationLit(_) | Minus =>
      self.parse_scalar_filter_stage()
    _ =>
      raise self.error_at(
        tok.span,
        "Unknown pipeline stage (expected spanset selector, `select`, `coalesce`, `by`, scalar filter, or metrics function)",
      )
  }
}

///|
fn Parser::parse_metrics_first_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Ident("rate") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `rate`"))
      ignore(self.expect(RParen, "`)` after `rate(`"))
      let group_by = self.parse_optional_by_clause()
      MetricsOp(Rate, None, group_by, tok.span)
    }
    Ident("count_over_time") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `count_over_time`"))
      ignore(self.expect(RParen, "`)` after `count_over_time(`"))
      let group_by = self.parse_optional_by_clause()
      MetricsOp(CountOverTime, None, group_by, tok.span)
    }
    Ident("avg_over_time")
    | Ident("min_over_time")
    | Ident("max_over_time")
    | Ident("sum_over_time")
    | Ident("histogram_over_time") => {
      let fn_name = match tok.kind {
        Ident(s) => s
        _ => ""
      }
      ignore(self.advance())
      let mfunc : @ast.MetricFunc = match fn_name {
        "avg_over_time" => AvgOverTime
        "min_over_time" => MinOverTime
        "max_over_time" => MaxOverTime
        "sum_over_time" => SumOverTime
        _ => HistogramOverTime
      }
      ignore(self.expect(LParen, "`(` after `\{fn_name}`"))
      let attr = self.parse_attr_ref()
      ignore(self.expect(RParen, "`)` after `\{fn_name}(...)`"))
      let group_by = self.parse_optional_by_clause()
      MetricsOp(mfunc, Some(attr), group_by, tok.span)
    }
    Ident("quantile_over_time") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `quantile_over_time`"))
      let attr = self.parse_attr_ref()
      ignore(self.expect(Comma, "`,` between attribute and quantile value"))
      let quantiles : Array[Double] = []
      while true {
        let q_tok = self.peek()
        let q = match q_tok.kind {
          FloatLit(f) => {
            ignore(self.advance())
            f
          }
          IntLit(i) => {
            ignore(self.advance())
            i.to_double()
          }
          _ =>
            raise self.error_at(
              q_tok.span,
              "Expected numeric quantile (e.g., 0.95) in `quantile_over_time`",
            )
        }
        quantiles.push(q)
        if self.peek().kind == Comma {
          ignore(self.advance())
        } else {
          break
        }
      }
      ignore(self.expect(RParen, "`)` after `quantile_over_time(...)`"))
      let group_by = self.parse_optional_by_clause()
      MetricsOp(QuantileOverTime(quantiles), Some(attr), group_by, tok.span)
    }
    Ident("compare") => {
      ignore(self.advance())
      ignore(self.expect(LParen, "`(` after `compare`"))
      let (filter_expr, _) = self.parse_spanset_filter()
      let mut top_n : Int32 = 10
      let mut start_ns : Int64 = 0L
      let mut end_ns : Int64 = 0L
      if self.peek().kind == Comma {
        ignore(self.advance())
        let n_tok = self.peek()
        match n_tok.kind {
          IntLit(n) => {
            ignore(self.advance())
            top_n = clamp_to_int32(n)
          }
          _ =>
            raise self.error_at(
              n_tok.span,
              "Expected integer `topN` in `compare(...)`",
            )
        }
        if self.peek().kind == Comma {
          ignore(self.advance())
          let s_tok = self.peek()
          match s_tok.kind {
            IntLit(sv) => {
              ignore(self.advance())
              start_ns = sv
            }
            _ =>
              raise self.error_at(
                s_tok.span,
                "Expected integer `start` timestamp in `compare(...)`",
              )
          }
          ignore(self.expect(Comma, "`,` before `end` timestamp in `compare`"))
          let e_tok = self.peek()
          match e_tok.kind {
            IntLit(ev) => {
              ignore(self.advance())
              end_ns = ev
            }
            _ =>
              raise self.error_at(
                e_tok.span,
                "Expected integer `end` timestamp in `compare(...)`",
              )
          }
        }
      }
      let close = self.expect(RParen, "`)` after `compare(...)`")
      let span = @lexer.SourceSpan::new(
        tok.span.start,
        close.span.end,
        tok.span.line,
        tok.span.col,
      )
      MetricsOp(Compare(filter_expr, top_n, start_ns, end_ns), None, [], span)
    }
    _ => raise self.error_at(tok.span, "Expected TraceQL metrics function")
  }
}

///|
fn clamp_to_int32(n : Int64) -> Int32 {
  if n > 2147483647L {
    2147483647
  } else {
    n.to_int()
  }
}

///|
fn Parser::parse_metrics_second_stage(
  self : Parser,
) -> @ast.PipelineStage raise ParseError {
  let tok = self.peek()
  let op : @ast.MetricsSecondStageOp = match tok.kind {
    Ident("topk") => {
      ignore(self.advance())
      TopK
    }
    Ident("bottomk") => {
      ignore(self.advance())
      BottomK
    }
    _ => raise self.error_at(tok.span, "Expected `topk` or `bottomk`")
  }
  ignore(self.expect(LParen, "`(` after `topk`/`bottomk`"))
  let lim_tok = self.peek()
  let limit = match lim_tok.kind {
    IntLit(n) => {
      ignore(self.advance())
      clamp_to_int32(n)
    }
    _ =>
      raise self.error_at(
        lim_tok.span,
        "Expected non-negative integer limit in `topk`/`bottomk`",
      )
  }
  let close = self.expect(RParen, "`)` after `topk`/`bottomk` limit")
  let span = @lexer.SourceSpan::new(
    tok.span.start,
    close.span.end,
    tok.span.line,
    tok.span.col,
  )
  MetricsSecondStage(op, limit, span)
}

///|
fn Parser::parse_agg_cmp_op(self : Parser) -> @ast.BinaryOp raise ParseError {
  let tok = self.peek()
  match tok.kind {
    Eq => {
      ignore(self.advance())
      Eq
    }
    NotEq => {
      ignore(self.advance())
      NotEq
    }
    Lt => {
      ignore(self.advance())
      Lt
    }
    LtEq => {
      ignore(self.advance())
      LtEq
    }
    Gt => {
      ignore(self.advance())
      Gt
    }
    GtEq => {
      ignore(self.advance())
      GtEq
    }
    _ =>
      raise self.error_at(
        tok.span,
        "Expected comparison operator (`=`, `!=`, `<`, `<=`, `>`, `>=`) in scalar filter",
      )
  }
}
