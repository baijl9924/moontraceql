///|
extern "js" fn read_file_js_ffi(path : String) -> String =
  #| function(path) {
  #|   try {
  #|     const fs = require("node:fs");
  #|     return "OK:" + fs.readFileSync(path, "utf8");
  #|   } catch (err) {
  #|     return "ERR:" + (err && err.message ? err.message : String(err));
  #|   }
  #| }

///|
fn read_text_file(path : String) -> Result[String, String] {
  let raw = read_file_js_ffi(path)
  if raw.has_prefix("OK:") {
    Ok(raw.clamped_view(start=3, end=raw.length()).to_owned())
  } else if raw.has_prefix("ERR:") {
    Err(raw.clamped_view(start=4, end=raw.length()).to_owned())
  } else {
    Err("Failed to read file `\{path}`")
  }
}
