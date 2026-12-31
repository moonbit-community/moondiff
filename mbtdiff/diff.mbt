///|
/// Compute a renderer-neutral MoonBit source diff (defaults to `DiffMode::Ast`).
///
/// Mode and status behavior:
/// - **AST mode:** Text-only edits with no structural change return
///   `NoStructuralChanges`; pure top-level declaration reordering returns
///   `Reordered` while preserving both source orders. Any fallback is attached
///   directly to the degraded `Whole` or per-declaration `DiffFragment`.
/// - **Sectioned Lexical mode:** Each changed declaration-owned range is emitted
///   in full (not cropped by `DiffOptions.context_lines`), while unchanged
///   declaration sections stay empty. Edits confined to whitespace-only lines
///   outside declaration ranges return `NoStructuralChanges`.
/// - **Whole Lexical mode:** Compares every source line using `context_lines`.
///
/// Path handling and test filtering:
/// - `old_name` and `new_name` (defaulting to `"old"` and `"new"`) are used for
///   script detection, test-file detection and parser diagnostics.
/// - Each `.mbtx` source can start with frontmatter. Both modes compare this
///   section by line, including delimiters, comments and blank lines. Mode
///   selection and in-file filters apply only to the body.
/// - With `ignore_tests=true`, if either path ends in `_test.mbt` or
///   `_wbtest.mbt` (case-sensitive), the pair is skipped before parsing
///   (including additions, deletions, and renames): identical sources still
///   return `Identical`, while differing sources return `IgnoredOnly` with an
///   empty `Whole` document, no fallbacks, and `ignore_reason() == Some(TestFile)`.
/// - When only in-file filters (top-level test blocks, comments, or blank lines)
///   exclude all changes, `ignore_reason()` returns `Some(FilteredContent)`;
///   all other statuses return `None`.
///
/// ```mbt check
/// test {
///   let result = @mbtdiff.diff(
///     "fn helper() { 1 }",
///     "fn helper() { 2 }",
///     old_name="helper_test.mbt",
///     new_name="helper.mbt",
///     options=DiffOptions(ignore_tests=true),
///   )
///   assert_true(result.status() is IgnoredOnly)
///   assert_true(result.ignore_reason() is Some(TestFile))
/// }
/// ```
pub fn diff(
  old_source : String,
  new_source : String,
  old_name~ : String = "old",
  new_name~ : String = "new",
  options~ : DiffOptions = Default::default(),
) -> DiffResult {
  if options.ignore_tests &&
    (@diff_ignore.is_test_file(old_name) || @diff_ignore.is_test_file(new_name)) {
    return @model.DiffResult::make(
      Whole({ document: { hunks: [], }, fallbacks: [], }),
      if old_source == new_source {
        Identical
      } else {
        IgnoredOnly
      },
      ignore_reason=TestFile,
    )
  }
  let mode = match options.mode {
    Ast => @alignment.AlignedDiffMode::Ast
    Lexical => Lexical
  }
  let result = @alignment.calculate_diff_document(
    old_source,
    new_source,
    old_name~,
    new_name~,
    context=options.context_lines,
    graph_limit=options.graph_limit,
    ignore_comments=options.ignore_comments,
    ignore_tests=options.ignore_tests,
    mode~,
  )
  @model.DiffResult::make(result.document, result.status)
}
