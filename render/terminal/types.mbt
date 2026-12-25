///|
/// Terminal-only display controls. Line-count hints reserve stable number
/// column widths when the calculated document contains only part of a file or
/// top-level section.
pub struct RenderOptions {
  use_color : Bool
  old_max_line : Int32?
  new_max_line : Int32?
}

///|
/// Construct terminal rendering options.
///
/// `old_max_line` and `new_max_line` fix line-number column widths when
/// rendering a single fragment or top-level section of a larger file.
#alias(new, pending_deprecated="Use `RenderOptions(...)` instead")
pub fn RenderOptions::RenderOptions(
  use_color~ : Bool = false,
  old_max_line? : Int32,
  new_max_line? : Int32,
) -> RenderOptions {
  { use_color, old_max_line, new_max_line, }
}

///|
pub impl Default for RenderOptions with fn default() {
  RenderOptions::new()
}
