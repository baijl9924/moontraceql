///|
fn read_text_file(path : String) -> Result[String, String] {
  Err(
    "Local file reading (`--file \{path}`) requires `--target native cmd/cli` (async stdlib fs) or `--target js cmd/main`",
  )
}
