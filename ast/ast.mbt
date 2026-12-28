///|
/// Attribute lookup scope in TraceQL.
#derive(Eq, Debug)
pub(all) enum AttrScope {
  Unscoped
  Span
  Resource
  Event
  Link
  Instrumentation
}

///|
/// Built-in TraceQL span/trace/event/link intrinsic fields.
#derive(Eq, Debug)
pub(all) enum Intrinsic {
  Duration
  Name
  Status
  StatusMessage
  Kind
  SpanId
  TraceId
  RootName
  RootServiceName
  TraceDuration
  NestedSetLeft
  NestedSetRight
  ChildCount
  Parent
  EventName
  EventTimeSinceStart
  LinkTraceId
  LinkSpanId
  InstrumentationName
  InstrumentationVersion
}

///|
/// Reference to an intrinsic or scoped attribute (including `parent.*` references).
#derive(Eq, Debug)
pub(all) enum AttributeRef {
  IntrinsicRef(Intrinsic)
  ScopedAttr(AttrScope, String)
  ParentIntrinsic(Intrinsic)
  ParentScopedAttr(AttrScope, String)
}

///|
/// Binary operators inside `{ ... }` field expressions and aggregate comparisons.
#derive(Eq, Debug)
pub(all) enum BinaryOp {
  And
  Or
  Eq
  NotEq
  RegexEq
  NotRegexEq
  Lt
  LtEq
  Gt
  GtEq
  Add
  Sub
  Mul
  Div
  Mod
  Pow
}

///|
/// Unary operators inside `{ ... }` field expressions.
#derive(Eq, Debug)
pub(all) enum UnaryOp {
  Not
  Neg
}

///|
/// Field predicate / arithmetic expression inside `{ ... }`.
#derive(Eq, Debug)
pub(all) enum FieldExpr {
  Empty
  Literal(@model.AttrValue)
  Attr(AttributeRef)
  Unary(UnaryOp, FieldExpr)
  Binary(BinaryOp, FieldExpr, FieldExpr)
}

///|
/// Structural and logical composition operators between spansets.
#derive(Eq, Debug)
pub(all) enum StructuralOp {
  Descendant // >>
  Child // >
  Ancestor // <<
  Parent // <
  Sibling // ~
  NotDescendant // !>>
  NotChild // !>
  NotAncestor // !<<
  NotParent // !<
  NotSibling // !~
  UnionDescendant // &>>
  UnionChild // &>
  UnionAncestor // &<<
  UnionParent // &<
  UnionSibling // &~
  Union // &&
  Or // ||
}

///|
/// Spanset expression tree (selectors combined by structural/logical operators).
#derive(Eq, Debug)
pub(all) enum SpansetExpr {
  Selector(FieldExpr, @lexer.SourceSpan)
  BinarySpanset(StructuralOp, SpansetExpr, SpansetExpr, @lexer.SourceSpan)
}

///|
/// TraceQL spanset aggregate functions used in pipeline filters (`| count() > 2`).
#derive(Eq, Debug)
pub(all) enum AggregateFunc {
  Count
  Avg
  Min
  Max
  Sum
}

///|
/// TraceQL Metrics aggregation operators (`| rate()`, `| quantile_over_time(...)`).
#derive(Eq, Debug)
pub(all) enum MetricFunc {
  Rate
  CountOverTime
  AvgOverTime
  MinOverTime
  MaxOverTime
  SumOverTime
  QuantileOverTime(Array[Double])
  HistogramOverTime
}

///|
/// Pipeline transformation, filtering, or metrics stage following `|`.
#derive(Eq, Debug)
pub(all) enum PipelineStage {
  Select(Array[AttributeRef], @lexer.SourceSpan)
  Coalesce(@lexer.SourceSpan)
  By(AttributeRef, @lexer.SourceSpan)
  AggregateFilter(
    AggregateFunc,
    AttributeRef?,
    BinaryOp,
    @model.AttrValue,
    @lexer.SourceSpan,
  )
  MetricsOp(MetricFunc, AttributeRef?, Array[AttributeRef], @lexer.SourceSpan)
}

///|
/// Complete parsed TraceQL v2 query AST.
#derive(Eq, Debug)
pub(all) struct Query {
  spanset : SpansetExpr
  pipeline : Array[PipelineStage]
  source : String
}
