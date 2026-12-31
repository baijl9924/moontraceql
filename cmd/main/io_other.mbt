///|
fn read_text_file(path : String) -> Result[String, String] {
  ignore(path)
  Err(
    "this build has no file access; use `moon run --target native cmd/cli` or `moon run --target js cmd/main`",
  )
}
