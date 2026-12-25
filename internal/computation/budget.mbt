///|
/// The structural-diff stage that requested work from the current independently
/// budgeted calculation scope.
#derive(Debug, Eq)
pub(all) enum Stage {
  TopLevelAlignment
  SyntaxMatching
  IntralineMatching
}

///|
/// Raised before work would exceed the current calculation scope's budget.
/// Independent scopes do not charge one aggregate file-level budget.
#derive(Debug, Eq)
pub(all) suberror ScopeLimitExceeded {
  ScopeLimitExceeded(stage~ : Stage, limit~ : UInt32)
}

///|
/// A monotonically-decreasing budget shared within one calculation scope.
/// Callers create fresh budgets for independent scopes. The limit is retained
/// so fallback metadata reports the scope ceiling rather than remaining work.
pub struct ScopeBudget {
  limit : UInt32
  remaining : Ref[UInt32]
}

///|
#alias(new, pending_deprecated="Use `ScopeBudget(...)` instead")
pub fn ScopeBudget::ScopeBudget(limit : UInt32) -> ScopeBudget {
  { limit, remaining: Ref(limit), }
}

///|
/// Return the default work ceiling for each independent calculation scope.
pub fn default_scope_limit() -> UInt32 {
  2_000_000
}

///|
pub fn ScopeBudget::charge(
  self : ScopeBudget,
  units : UInt32,
  stage : Stage,
) -> Unit raise ScopeLimitExceeded {
  if units > self.remaining.val {
    raise ScopeLimitExceeded(stage~, limit=self.limit)
  }
  self.remaining.val -= units
}

///|
/// Charge `rows * columns` units without first multiplying potentially large
/// dimensions. This check must precede every corresponding matrix allocation.
pub fn ScopeBudget::charge_matrix(
  self : ScopeBudget,
  rows : Int32,
  columns : Int32,
  stage : Stage,
) -> Unit raise ScopeLimitExceeded {
  if rows < 0 || columns < 0 {
    raise ScopeLimitExceeded(stage~, limit=self.limit)
  }
  let rows = rows.reinterpret_as_uint()
  let columns = columns.reinterpret_as_uint()
  if rows != 0 && columns > self.remaining.val / rows {
    raise ScopeLimitExceeded(stage~, limit=self.limit)
  }
  self.charge(rows * columns, stage)
}
