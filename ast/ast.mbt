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
/// Built-in TraceQL span/trace/event/link intrinsic fields (Grafana Tempo v2.9.5).
#derive(Eq, Debug)
pub(all) enum Intrinsic {
  Duration
  Name
  Status
  StatusMessage
  Kind
  SpanId
  ParentId
  TraceId
  RootName
  RootServiceName
  TraceDuration
  NestedSetLeft
  NestedSetRight
  NestedSetParent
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
  /// `parent.name` or `parent.span:name`, with the name as it was written, which
  /// Tempo repeats in metrics labels
  ParentIntrinsic(Intrinsic, String)
  /// `parent.span.x`, or `parent..x` for `Unscoped`
  ParentScopedAttr(AttrScope, String)
  /// `parent.x`. Tempo's metrics functions tell it apart from `parent..x`.
  ParentAttr(String)
}

///|
/// Binary operators inside `{ ... }` field expressions and scalar/aggregate expressions.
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
/// Field predicate / arithmetic expression inside `{ ... }`, `by(...)`, or `avg(...)`.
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
/// Spanset expression tree (selectors, parenthesized pipelines, and structural/logical ops).
#derive(Eq, Debug)
pub(all) enum SpansetExpr {
  Selector(FieldExpr, @lexer.SourceSpan)
  BinarySpanset(StructuralOp, SpansetExpr, SpansetExpr, @lexer.SourceSpan)
  PipelineExpr(Array[PipelineStage], @lexer.SourceSpan)
}

///|
/// TraceQL spanset aggregate functions used in scalar filters (`| count() > 2`).
#derive(Eq, Debug)
pub(all) enum AggregateFunc {
  Count
  Avg
  Min
  Max
  Sum
}

///|
/// Scalar expression in a pipeline filter (`count() > 2`, `max(1 + .a) - min(.a) > 3`,
/// `({ true } | count()) + ({ false } | count()) = 1`).
#derive(Eq, Debug)
pub(all) enum ScalarExpr {
  ScalarLiteral(@model.AttrValue)
  AggregateExpr(AggregateFunc, FieldExpr?)
  ScalarPipeline(
    Array[PipelineStage],
    AggregateFunc,
    FieldExpr?,
    @lexer.SourceSpan,
  )
  ScalarBinary(BinaryOp, ScalarExpr, ScalarExpr)
}

///|
/// TraceQL Metrics first-stage aggregation operators (`rate()`, `quantile_over_time(...)`, `compare(...)`).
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
  Compare(FieldExpr, Int32, Int64, Int64)
}

///|
/// TraceQL Metrics second-stage operators (`topk(N)`, `bottomk(N)`).
#derive(Eq, Debug)
pub(all) enum MetricsSecondStageOp {
  TopK
  BottomK
}

///|
/// Query execution hint attached via trailing `with (key=value, ...)`.
#derive(Eq, Debug)
pub(all) struct QueryHint {
  name : String
  value : @model.AttrValue
  span : @lexer.SourceSpan
}

///|
/// Pipeline transformation, filtering, or metrics stage following `|` (or implicit root).
#derive(Eq, Debug)
pub(all) enum PipelineStage {
  SpansetStage(SpansetExpr, @lexer.SourceSpan)
  Select(Array[AttributeRef], @lexer.SourceSpan)
  Coalesce(@lexer.SourceSpan)
  By(FieldExpr, @lexer.SourceSpan)
  ScalarFilter(BinaryOp, ScalarExpr, ScalarExpr, @lexer.SourceSpan)
  MetricsOp(MetricFunc, AttributeRef?, Array[AttributeRef], @lexer.SourceSpan)
  MetricsSecondStage(MetricsSecondStageOp, Int32, @lexer.SourceSpan)
}

///|
/// Complete parsed TraceQL query AST (Grafana Tempo v2.9.5 compatible).
#derive(Eq, Debug)
pub(all) struct Query {
  spanset : SpansetExpr
  has_implicit_root : Bool
  pipeline : Array[PipelineStage]
  hints : Array[QueryHint]
  source : String
}
