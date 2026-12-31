// The command line for every target. Only the JavaScript build can read files;
// cmd/cli does that for native and Wasm.

///|
fn finish(outcome : @command.Outcome) -> Unit {
  println(outcome.text)
  if outcome.exit_code != 0 {
    @env.exit(outcome.exit_code)
  }
}

///|
fn main {
  match @command.parse(@env.args()) {
    Err(outcome) => finish(outcome)
    Ok(command) =>
      match command.file {
        None => finish(command.run(None))
        Some(path) =>
          match read_text_file(path) {
            Ok(content) => finish(command.run(Some(content)))
            Err(reason) => finish(command.unreadable(reason))
          }
      }
  }
}
