///|
test "script boundaries use UTF-16 offsets and original line coordinates" {
  for newline in ["\n", "\r\n", "\r"] {
    let prefix = [
      "\u{FEFF}----", "// 中文😀", "permissions(network: )", "-----", "",
    ].join(newline)
    let source = prefix + "fn f() { 1 }"
    let layout = source_layout(source, name="example.mbtx")
    assert_eq(layout.body_offset, prefix.length())
    assert_eq(layout.header_lines, 4)
    let body = layout.parse_body()
    assert_true(body.diagnostics_view().is_empty())
    let units = collect_impl_units_detailed(source, body.root(), false).units
    assert_true(
      units
      is [{ range: { start: 4, len: 1, }, context: Some("fn f() { 1 }"), .. }],
    )
    for name in ["example.mbt", ""] {
      let plain = source_layout(source, name~)
      assert_eq(plain.header_lines, 0)
      assert_eq(plain.body_offset, 0)
    }
  }
}

///|
test "root list and graph fallback compare only the script body" {
  let old = "/// trailing old"
  let new = "/// trailing new"
  for (mode, graph_limit) in [(Ast, 3000000U), (Ast, 0U), (Lexical, 0U)] {
    let plain = calculate_diff_document(old, new, mode~, graph_limit~)
    let script = calculate_diff_document(
      "---\n---\n" + old,
      "----\n// more\n\n----\n" + new,
      old_name="old.mbtx",
      new_name="new.mbtx",
      mode~,
      graph_limit~,
    )
    let top = top_level_for_test(script)
    guard top.sections
      is [
        Matched(diff=header, ..),
        Matched(
          old={ start: 2, len: 1, },
          new={ start: 4, len: 1, },
          diff=body,
          ..
        ),
      ] else {
      fail("expected separate header and root-list sections")
    }
    assert_true(header.fallbacks.is_empty())
    assert_true(body == whole_fragment_for_test(plain))
    assert_false(body.document.hunks.is_empty())
  }
}

///|
test "top-level budget exhaustion leaves script headers outside the fallback" {
  let old = "fn stable() {}\nfn Worker::old_name() { body() }"
  let new = "fn stable() {}\nfn Worker::new_name() { body() }"
  let limited = calculate_diff_document_with_scope_limit(
    "---\n// old\n---\n" + old,
    "---\n---\n" + new,
    "old.mbtx",
    "new.mbtx",
    3,
    3_000_000,
    false,
    0,
  )
  let top = top_level_for_test(limited)
  guard top.sections
    is [
      Matched(diff=header, ..),
      Matched(
        old={ start: 3, len: 2, },
        new={ start: 2, len: 2, },
        diff=body,
        ..
      ),
    ] else {
    fail("expected fallback on the whole body")
  }
  assert_true(header.fallbacks.is_empty())
  assert_true(
    body.fallbacks
    is [ComputationLimitExceeded(stage=TopLevelAlignment, limit=0)],
  )
  assert_true(body.document == lexical_source_document(old, new, 3, false))
}

///|
test "a missing script body has no section range or trailing phantom line" {
  for mode in [Ast, Lexical] {
    let header = "---\n---\n"
    let source = header + "fn f() { 1 }"
    let insert = top_level_for_test(
      calculate_diff_document(
        header,
        source,
        old_name="a.mbtx",
        new_name="b.mbtx",
        mode~,
      ),
    )
    assert_true(insert.old_order is [0])
    assert_true(insert.new_order is [0, 1])
    guard insert.sections
      is [Matched(..), Inserted(new={ start: 2, len: 1, }, diff~, ..)] else {
      fail("expected a body insertion")
    }
    assert_true(diff.document.hunks is [{ old_len: 0, new_len: 1, .. }])
    let delete = top_level_for_test(
      calculate_diff_document(
        source,
        header,
        old_name="a.mbtx",
        new_name="b.mbtx",
        mode~,
      ),
    )
    assert_true(delete.old_order is [0, 1])
    assert_true(delete.new_order is [0])
    assert_true(
      delete.sections is [Matched(..), Deleted(old={ start: 2, len: 1, }, ..)],
    )
  }
}
