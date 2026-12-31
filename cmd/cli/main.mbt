// The command line with file access on native and Wasm, through the asynchronous
// file system of the standard library.

///|
fn finish(outcome : @command.Outcome) -> Unit {
  println(outcome.text)
  if outcome.exit_code != 0 {
    @env.exit(outcome.exit_code)
  }
}

///|
async fn main {
  match @command.parse(@env.args()) {
    Err(outcome) => finish(outcome)
    Ok(command) =>
      match command.file {
        None => finish(command.run(None))
        Some(path) => {
          let content = @fs.read_text(path) catch {
            error => {
              finish(command.unreadable("\{error}"))
              return
            }
          }
          finish(command.run(Some(content)))
        }
      }
  }
}
