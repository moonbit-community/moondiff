///|
let attribute_docs : Array[String] = [
  "///|", "/// Creates a view of a portion of the array.",
]

///|
let attribute_line : String = "#intrinsic(\"%array.get_view\")"

///|
fn attribute_source(with_attribute : Bool) -> String {
  let lines = attribute_docs.copy()
  if with_attribute {
    lines.push(attribute_line)
  }
  lines.push_iter(
    [
      "pub fn[T] Array::get_view(", "  self : Array[T],", "  start~ : Int = 0,",
      "  end? : Int,", ") -> ArrayView[T]? {", "  let len = self.length()", "  let end = end.unwrap_or(len)",
      "  guard start >= 0 && start <= end && end <= len else { None }", "  Some(self[start:end])",
      "}",
    ].iter(),
  )
  lines.join("\n")
}

///|
fn assert_attribute_rows(
  document : @mbtdiff.HunkDocument,
  reverse : Bool,
  ignore_comments : Bool,
) -> Unit raise {
  let paired_docs : Array[String] = []
  let changes : Array[String] = []
  let old_indexes : Array[Int32] = []
  let new_indexes : Array[Int32] = []
  for hunk in document.hunks {
    for block in hunk.blocks {
      match block {
        ContextBlock(lines) =>
          for line in lines {
            old_indexes.push(line.old_index)
            new_indexes.push(line.new_index)
            if attribute_docs.contains(line.text) {
              assert_false(ignore_comments)
              paired_docs.push(line.text)
            }
          }
        ChangeBlock(rows) | IgnoredBlock(rows) =>
          for row in rows {
            match row {
              Paired(old, new) => {
                old_indexes.push(old.index)
                new_indexes.push(new.index)
                assert_eq(old.text(), new.text())
                for line in [old, new] {
                  assert_true(line.segments.all(s => s.kind != Changed))
                }
                if attribute_docs.contains(old.text()) {
                  paired_docs.push(old.text())
                  if ignore_comments {
                    assert_true(block is IgnoredBlock(_))
                    assert_true(old.segments.all(s => s.kind is Ignored))
                    assert_true(new.segments.all(s => s.kind is Ignored))
                  }
                }
              }
              OldOnly(line) | NewOnly(line) => {
                assert_true(block is ChangeBlock(_))
                assert_eq(line.text(), attribute_line)
                assert_eq(row is OldOnly(_), reverse)
                changes.push(line.text())
                if reverse {
                  old_indexes.push(line.index)
                } else {
                  new_indexes.push(line.index)
                }
              }
            }
          }
      }
    }
  }
  assert_eq(paired_docs, attribute_docs)
  assert_eq(changes, [attribute_line])
  assert_eq(old_indexes, [ for i in 0..<(if reverse { 13 } else { 12 }) => i ])
  assert_eq(new_indexes, [ for i in 0..<(if reverse { 12 } else { 13 }) => i ])
}

///|
test "attribute changes keep shared documentation paired in matched AST and lexical sections" {
  for mode in [@mbtdiff.Ast, Lexical] {
    for ignore_comments in [false, true] {
      for ignore_tests in [false, true] {
        for reverse in [false, true] {
          let result = @mbtdiff.diff(
            attribute_source(reverse),
            attribute_source(!reverse),
            options=DiffOptions(
              mode~,
              ignore_comments~,
              ignore_tests~,
              context_lines=100,
            ),
          )
          assert_true(result.status() is Changed)
          guard result.document()
            is TopLevel({ sections: [Matched(diff~, ..)], .. }) else {
            fail("attribute changes must retain one matched declaration")
          }
          assert_true(diff.fallbacks.is_empty())
          assert_attribute_rows(diff.document, reverse, ignore_comments)
        }
      }
    }
  }
}

///|
test "attribute comment alignment survives ignored tests and graph limit fallback" {
  for mode in [@mbtdiff.Ast, Lexical] {
    for graph_limit in [0U, 30000U] {
      for reverse in [false, true] {
        let result = @mbtdiff.diff(
          attribute_source(reverse) + "\ntest { old_test() }",
          attribute_source(!reverse) + "\ntest { new_test() }",
          options=DiffOptions(
            mode~,
            graph_limit~,
            ignore_comments=true,
            ignore_tests=true,
            context_lines=100,
          ),
        )
        assert_true(result.status() is Changed)
        guard result.document()
          is TopLevel({ sections: [Matched(diff~, ..)], .. }) else {
          fail(
            "expected the matched production declaration with tests filtered",
          )
        }
        if mode is Ast && graph_limit == 0 {
          assert_true(diff.fallbacks is [GraphLimitExceeded(limit=0)])
        } else {
          assert_true(diff.fallbacks.is_empty())
        }
        assert_attribute_rows(diff.document, reverse, true)
      }
    }
  }
}

///|
test "attribute comment alignment survives whole file parse fallback" {
  for mode in [@mbtdiff.Ast, Lexical] {
    for reverse in [false, true] {
      let result = @mbtdiff.diff(
        attribute_source(reverse) + " fn broken(",
        attribute_source(!reverse) + " fn broken(",
        options=DiffOptions(mode~, ignore_comments=true, context_lines=100),
      )
      assert_true(result.status() is Changed)
      guard result.document() is Whole(diff) else {
        fail("expected whole file parse fallback")
      }
      assert_true(diff.fallbacks is [ParseError(..)])
      assert_attribute_rows(diff.document, reverse, true)
    }
  }
}

///|
test "rewritten Malformed docs stay above its visibility attribute in Token, Tree and fallbacks" {
  // moonbitlang/core#5013, encoding/hex/decode.mbt:15–24.
  let prefix = [
    "///|", "/// Error type for malformed hexadecimal input.", "///",
  ]
  let old_docs = [
    "/// `Malformed(input)` reports that `input` has odd length or contains a", "/// character that is not a hexadecimal digit.",
  ]
  let new_docs = [
    "/// Raised when the input has odd length or contains a character that is not",
    "/// a hexadecimal digit.",
  ]
  let visibility = "#visibility(change_to=\"abstract\")"
  let declaration = [
    "#derive(@debug.Debug)", "pub suberror Malformed {", "  Malformed(StringView)",
    "}",
  ]
  for
    (mode, graph_limit, parse_fallback) in [
      (@mbtdiff.Lexical, 30000U, false),
      (@mbtdiff.Ast, 30000U, false),
      (@mbtdiff.Ast, 0U, false),
      (@mbtdiff.Ast, 30000U, true),
      (@mbtdiff.Lexical, 30000U, true),
    ] {
    let trailer = if parse_fallback { ["fn broken("] } else { [] }
    let old_source = [..prefix, ..old_docs, ..declaration, ..trailer]
    let new_source = [
      ..prefix, ..new_docs, visibility, ..declaration, ..trailer,
    ]
    let result = @mbtdiff.diff(
      old_source.join("\n"),
      new_source.join("\n"),
      options=DiffOptions(
        mode~,
        graph_limit~,
        ignore_comments=true,
        context_lines=100,
      ),
    )
    assert_true(result.status() is Changed)
    let fragment = match result.document() {
      Whole(diff) => {
        assert_true(parse_fallback)
        assert_true(diff.fallbacks is [ParseError(..)])
        diff
      }
      TopLevel({ sections: [Matched(diff~, ..)], .. }) => {
        assert_false(parse_fallback)
        if graph_limit == 0 {
          assert_true(diff.fallbacks is [GraphLimitExceeded(limit=0)])
        } else {
          assert_true(diff.fallbacks.is_empty())
        }
        diff
      }
      _ =>
        fail("expected one matched declaration or a whole-file parse fallback")
    }
    let old_seen : Array[(Int32, String)] = []
    let new_seen : Array[(Int32, String)] = []
    let rewrites : Array[(Int32, Int32)] = []
    let changes : Array[(Int32, String)] = []
    for hunk in fragment.document.hunks {
      for block in hunk.blocks {
        match block {
          ContextBlock(lines) =>
            for line in lines {
              old_seen.push((line.old_index, line.text))
              new_seen.push((line.new_index, line.text))
            }
          ChangeBlock(rows) | IgnoredBlock(rows) =>
            for row in rows {
              match row {
                Paired(old, new) => {
                  old_seen.push((old.index, old.text()))
                  new_seen.push((new.index, new.text()))
                  if old.text() != new.text() {
                    assert_true(block is IgnoredBlock(_))
                    assert_true(changes.is_empty())
                    assert_true(
                      old.segments.all(segment => segment.kind is Ignored),
                    )
                    assert_true(
                      new.segments.all(segment => segment.kind is Ignored),
                    )
                    rewrites.push((old.index, new.index))
                  } else {
                    assert_true(
                      old.segments.all(segment => segment.kind != Changed),
                    )
                    assert_true(
                      new.segments.all(segment => segment.kind != Changed),
                    )
                  }
                }
                NewOnly(line) => {
                  assert_true(block is ChangeBlock(_))
                  new_seen.push((line.index, line.text()))
                  changes.push((line.index, line.text()))
                }
                OldOnly(_) => fail("unexpected old-only row in Malformed diff")
              }
            }
        }
      }
    }
    assert_eq(rewrites, [(3, 3), (4, 4)])
    assert_eq(changes, [(5, visibility)])
    assert_eq(old_seen, [ for i, line in old_source => (i, line) ])
    assert_eq(new_seen, [ for i, line in new_source => (i, line) ])
  }
}
