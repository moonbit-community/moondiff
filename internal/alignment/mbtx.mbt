///|
// Keep the parser input separate from the CST so combining sections never
// extends the lifetime of either parse tree.
priv struct SourceLayout {
  name : String
  source : String
  parser_source : String
  header_lines : Int32
  body_offset : Int32
}

///|
fn source_layout(source : String, name~ : String = "") -> SourceLayout {
  let parser_source = normalize_lone_cr(source)
  if !name.has_suffix(".mbtx") {
    return { name, source, parser_source, header_lines: 0, body_offset: 0, }
  }
  let split = @frontmatter.split(parser_source, name~)
  {
    name,
    source,
    parser_source,
    header_lines: split.body_start.lnum - 1,
    body_offset: split.body_offset,
  }
}

///|
fn SourceLayout::parse_body(self : Self) -> @cst.ParseResult {
  if self.header_lines == 0 {
    @cst.parse_structure(self.parser_source, name=self.name)
  } else {
    // Parse the full script to keep positions relative to the original file.
    @cst.parse_mbtx(self.parser_source, name=self.name).body
  }
}

///|
// Use the physical line count to exclude the empty line after the closing
// delimiter, while retaining the last line of an unclosed header at EOF.
fn SourceLayout::header(self : Self) -> ArrayView[String] {
  if self.header_lines == 0 {
    return []
  }
  @source_text.split_lines(self.source[:self.body_offset].to_owned())[:self.header_lines]
}

///|
fn SourceLayout::body_text(self : Self) -> StringView {
  self.source[self.body_offset:]
}

///|
fn SourceLayout::body_view(
  self : Self,
  ignored_ranges : ArrayView[@basic.Location],
  ignore_comments : Bool,
) -> SourceView {
  let view = SourceView::from_source(
    self.source,
    ignored_ranges~,
    ignore_comments~,
  )
  if self.header_lines == 0 {
    return view
  }
  let len = if self.body_offset == self.source.length() {
    0
  } else {
    view.source_lines.length() - self.header_lines
  }
  view.slice(self.header_lines, len)
}

///|
fn SourceLayout::body_range(self : Self) -> @model.LineRange {
  let len = if self.body_offset == self.source.length() {
    0
  } else {
    @source_text.line_ranges(self.body_text().to_owned()).length()
  }
  { start: self.header_lines, len, }
}

///|
fn combine_script_diff(
  old_layout : SourceLayout,
  new_layout : SourceLayout,
  body : DetailedDiffResult,
  context : Int32,
) -> DetailedDiffResult {
  let header = @linediff.line_diff(
    old=old_layout.header(),
    new=new_layout.header(),
    context~,
  )
  let sections : Array[DiffSection] = []
  let old_order : Array[Int32] = []
  let new_order : Array[Int32] = []
  fn append_section(
    old : @model.LineRange,
    new : @model.LineRange,
    context : String?,
    diff : DiffFragment,
  ) -> Unit {
    if old.len > 0 {
      old_order.push(sections.length())
    }
    if new.len > 0 {
      new_order.push(sections.length())
    }
    if old.len > 0 && new.len > 0 {
      sections.push(
        Matched(old~, new~, old_context=context, new_context=context, diff~),
      )
    } else if old.len > 0 {
      sections.push(Deleted(old~, old_context=context, diff~))
    } else if new.len > 0 {
      sections.push(Inserted(new~, new_context=context, diff~))
    }
  }

  append_section(
    { start: 0, len: old_layout.header_lines, },
    { start: 0, len: new_layout.header_lines, },
    Some("Frontmatter"),
    diff_fragment(header, None),
  )
  let (reordered, body_status) = match body.document {
    TopLevel(top) => {
      sections.append(top.sections)
      for i in top.old_order {
        old_order.push(i + 1)
      }
      for i in top.new_order {
        new_order.push(i + 1)
      }
      (top.reordered, body.status)
    }
    Whole(diff) => {
      let changed = !diff.document.hunks.is_empty()
      if changed || !diff.fallbacks.is_empty() {
        append_section(
          old_layout.body_range(),
          new_layout.body_range(),
          None,
          diff,
        )
      }
      // A fallback can carry diagnostics even when the lines compare equal.
      let status : DiffStatus = if changed {
        Changed
      } else if body.status is IgnoredOnly {
        IgnoredOnly
      } else {
        NoStructuralChanges
      }
      (false, status)
    }
  }
  {
    document: TopLevel({
      sections: sections[:],
      old_order: old_order[:],
      new_order: new_order[:],
      reordered,
    }),
    status: if header.hunks.is_empty() {
      body_status
    } else {
      Changed
    },
  }
}
