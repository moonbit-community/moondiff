///|
fn script_diff(
  old : String,
  new : String,
  options~ : @mbtdiff.DiffOptions = Default::default(),
) -> @mbtdiff.DiffResult {
  @mbtdiff.diff(old, new, old_name="old.mbtx", new_name="new.mbtx", options~)
}

///|
test "version changes use line context and skip even a malformed unchanged body" {
  let old = "---\nimport { \"moonbitlang/x@0.4.0\" }\n---\nfn broken("
  let new = "---\nimport { \"moonbitlang/x@0.5.0\" }\n---\nfn broken("
  assert_true(script_diff(old, old).status() is Identical)
  for mode in [@mbtdiff.DiffMode::Ast, Lexical] {
    let result = script_diff(
      old,
      new,
      options=DiffOptions(mode~, context_lines=0),
    )
    assert_true(result.status() is Changed)
    guard result.document()
      is TopLevel(
        {
          sections: [
            Matched(
              old={ start: 0, len: 3, },
              new={ start: 0, len: 3, },
              old_context=Some("Frontmatter"),
              new_context=Some("Frontmatter"),
              diff~,
            ),
          ],
          ..
        },
      ) else {
      fail("expected just the frontmatter")
    }
    assert_true(diff.fallbacks.is_empty())
    assert_true(
      diff.document.hunks
      is [{ old_start: 1, new_start: 1, old_len: 1, new_len: 1, .. }],
    )
    assert_true(
      public_document_has_changed_segment_containing(result.document(), "0.5.0"),
    )
  }
}

///|
test "headerless scripts and script bodies follow the requested diff mode" {
  let old = "fn format() { 1 }"
  let new = "fn format() {\n  1\n}"
  let header = "---\npermissions(network: )\n---\n"
  for mode in [@mbtdiff.DiffMode::Ast, Lexical] {
    let options = @mbtdiff.DiffOptions(mode~)
    let plain = @mbtdiff.diff(old, new, options~)
    let bare = script_diff(old, new, options~)
    assert_true(bare.document() == plain.document())
    assert_true(bare.status() == plain.status())
    let script = script_diff(header + old, header + new, options~)
    assert_true(script.status() == plain.status())
    assert_true(public_fallbacks(script.document()).is_empty())
    guard script.document()
      is TopLevel(
        {
          sections: [
            Matched(diff=front, ..),
            Matched(
              old={ start: 3, len: 1, },
              new={ start: 3, len: 3, },
              diff=body,
              ..
            ),
          ],
          ..
        },
      ) else {
      fail("expected the function after the invalid header")
    }
    assert_true(front.document.hunks.is_empty())
    assert_true(body == public_fragments(plain.document())[0])
  }
}

///|
test "mixed file types insert and delete the header independently" {
  let plain = "fn f() { 1 }"
  let script = "---\n---\nfn f() { 2 }"
  let added = @mbtdiff.diff(plain, script, old_name="a.mbt", new_name="a.mbtx")
  guard added.document() is TopLevel(add) else {
    fail("expected inserted header")
  }
  assert_true(add.old_order is [1])
  assert_true(add.new_order is [0, 1])
  assert_true(
    add.sections
    is [
      Inserted(new={ start: 0, len: 2, }, new_context=Some("Frontmatter"), ..),
      Matched(old={ start: 0, .. }, new={ start: 2, .. }, ..),
    ],
  )
  let removed = @mbtdiff.diff(
    script,
    plain,
    old_name="a.mbtx",
    new_name="a.mbt",
  )
  guard removed.document() is TopLevel(del) else {
    fail("expected removed header")
  }
  assert_true(del.old_order is [0, 1])
  assert_true(del.new_order is [1])
  assert_true(
    del.sections
    is [
      Deleted(old={ start: 0, len: 2, }, old_context=Some("Frontmatter"), ..),
      Matched(old={ start: 2, .. }, new={ start: 0, .. }, ..),
    ],
  )
}

///|
test "script reorders retain UUID matches and independent source orders" {
  let header = "---\n---\n"
  let first = "///|UUID(first)\nfn first() { 1 }"
  let second = "///|UUID(second)\nfn second() { 2 }"
  let old = header + first + "\n" + second
  let moved = second + "\n" + first
  let pure = script_diff(old, header + moved)
  assert_true(pure.status() is Reordered)
  let mixed = script_diff(old, "---\n// config\n---\n" + moved)
  assert_true(mixed.status() is Changed)
  let renamed = script_diff(
    old,
    header + second + "\n///|UUID(first)\nfn renamed() { run() }",
  )
  assert_true(renamed.status() is Changed)
  for result in [pure, mixed, renamed] {
    guard result.document() is TopLevel(top) else {
      fail("expected reordered sections")
    }
    assert_true(top.reordered)
    assert_true(top.old_order is [0, 1, 2])
    assert_true(top.new_order is [0, 2, 1])
    assert_true(top.sections is [Matched(..), Matched(..), Matched(..)])
    assert_true(public_fallbacks(result.document()).is_empty())
  }
}

///|
test "filters leave header comments and blank lines intact in script test files" {
  let old = "---\n// old\n---\n"
  let new = "---\n// new\n\n---\n"
  for mode in [@mbtdiff.DiffMode::Ast, Lexical] {
    let options = @mbtdiff.DiffOptions(
      ignore_tests=true,
      ignore_comments=true,
      mode~,
    )
    let before = "// before\ntest \"sample\" { old_test() }"
    let after = "// after\ntest \"sample\" { new_test() }"
    let ignored = script_diff(old + before, old + after, options~)
    assert_true(ignored.status() is IgnoredOnly)
    assert_true(ignored.ignore_reason() is Some(FilteredContent))
    let changed = @mbtdiff.diff(
      old + before,
      new + after,
      old_name="a_test.mbtx",
      new_name="a_wbtest.mbtx",
      options~,
    )
    assert_true(changed.status() is Changed)
    assert_true(changed.ignore_reason() is None)
    guard changed.document() is TopLevel({ sections: [Matched(diff~, ..)], .. }) else {
      fail("expected only frontmatter changes")
    }
    assert_true(diff.document.hunks is [{ old_len: 3, new_len: 4, .. }])
  }
}

///|
test "only script body diagnostics trigger fallback, with original locations" {
  let result = script_diff(
    "---\npermissions(network: )\n---\nfn ok() {}", "---\n---\nfn broken(",
  )
  guard result.document()
    is TopLevel(
      {
        sections: [
          Matched(diff=header, ..),
          Matched(
            old={ start: 3, len: 1, },
            new={ start: 2, len: 1, },
            diff=body,
            ..
          ),
        ],
        ..
      },
    ) else {
    fail("expected the header and a whole-body fallback")
  }
  assert_true(header.fallbacks.is_empty())
  guard body.fallbacks is [ParseError(sides=[New], detail~)] else {
    fail("expected a new-side parse error")
  }
  assert_true(detail.contains("new.mbtx-3:"), msg=detail)
  assert_true(
    body.document.hunks
    is [{ old_start: 0, new_start: 0, old_len: 1, new_len: 1, .. }],
  )
}

///|
test "unclosed headers preserve BOM, delimiters and the final line at EOF" {
  let result = script_diff("", "\u{FEFF}----\r\n// 中文😀\r\n---")
  guard result.document()
    is TopLevel(
      { sections: [Inserted(new={ start: 0, len: 3, }, diff~, ..)], .. },
    ) else {
    fail("expected one unclosed header")
  }
  assert_true(diff.fallbacks.is_empty())
  guard diff.document.hunks
    is [
      {
        blocks: [ChangeBlock([NewOnly(first), NewOnly(second), NewOnly(last)])],
        ..
      },
    ] else {
    fail("expected all original lines")
  }
  assert_eq(first.text(), "\u{FEFF}----")
  assert_eq(second.text(), "// 中文😀")
  assert_eq(last.text(), "---")
}

///|
test "script body renames keep local hunks after a multiline header deletion" {
  let old = "\u{FEFF}----\r\n// 😀\r\n\r\n----\r\nfn stable() {}\r\nfn Worker::old_name() { body() }"
  let new = "---\n---\nfn stable() {}\nfn Worker::new_name() { body() }"
  let result = script_diff(old, new)
  guard result.document() is TopLevel(top) else {
    fail("expected script sections")
  }
  guard top.sections
    is [
      Matched(..),
      Matched(..),
      Matched(old={ start: 5, len: 1, }, new={ start: 3, len: 1, }, diff~, ..),
    ] else {
    fail("expected the renamed method to remain paired")
  }
  assert_true(diff.fallbacks.is_empty())
  assert_true(diff.document.hunks is [{ old_start: 0, new_start: 0, .. }])
  assert_true(
    public_document_has_changed_segment_containing(
      result.document(),
      "new_name",
    ),
  )
}

///|
test "newline style alone makes no effective change to a script root list" {
  let old = "---\n---\n/// trailing\n"
  let new = "---\r\n---\r\n/// trailing\r\n"
  for mode in [@mbtdiff.DiffMode::Ast, Lexical] {
    let result = script_diff(old, new, options=DiffOptions(mode~))
    assert_true(public_document_is_empty(result.document()))
    assert_true(result.status() is NoStructuralChanges)
  }
}

///|
test "an empty fallback preserves its reason without reporting an edit" {
  let result = script_diff(
    "---\n---\nfn broken(\n", "---\r\n---\r\nfn broken(\r\n",
  )
  assert_true(public_document_is_empty(result.document()))
  assert_true(public_fallbacks(result.document()) is [ParseError(..)])
  assert_true(result.status() is NoStructuralChanges)
}
