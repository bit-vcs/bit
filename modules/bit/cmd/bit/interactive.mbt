///|
fn has_interactive_add_flag(args : Array[String]) -> Bool {
  for arg in args {
    if arg == "-p" || arg == "--patch" || arg == "-i" || arg == "--interactive" {
      return true
    }
  }
  false
}

///|
fn add_interactive_delegate_argv(args : Array[String]) -> Array[String] {
  let argv = ["add"]
  for arg in args {
    argv.push(arg)
  }
  argv
}

///|
async fn run_add_interactive_process(
  program : String,
  argv : Array[String],
  process_runner~ : (async (String, Array[String]) -> Int32 noraise)? = None,
) -> Int32 {
  match process_runner {
    Some(run) => run(program, argv)
    None =>
      @process.run(
        program,
        argv,
        inherit_env=true,
        stdin=Stdin,
        stdout=Stdout,
        stderr=Stderr,
      ).exit_code
  }
}

///|
async fn default_add_interactive_runner(
  args : Array[String],
  process_runner~ : (async (String, Array[String]) -> Int32 noraise)? = None,
) -> Int32 {
  run_add_interactive_process(
    resolve_real_git_for_dispatch(),
    add_interactive_delegate_argv(args),
    process_runner~,
  )
}

///|
async fn run_add_interactive(
  args : Array[String],
  runner~ : (async (Array[String]) -> Int32 noraise)? = None,
) -> Unit raise Error {
  if runner is None && git_fallback_disabled() {
    exit_no_git_fallback("git add --interactive")
  }
  let code = match runner {
    Some(run) => run(args)
    None => default_add_interactive_runner(args)
  }
  if code != 0 {
    raise @bitcore.GitError::InvalidObject(
      "git add --patch failed with exit code \{code}",
    )
  }
}

///|
fn resolve_sequence_editor() -> String? {
  match @env.get_env_var("GIT_SEQUENCE_EDITOR") {
    Some(cmd) if cmd.trim().to_owned().length() > 0 => Some(cmd)
    _ =>
      match @env.get_env_var("GIT_EDITOR") {
        Some(cmd) if cmd.trim().to_owned().length() > 0 => Some(cmd)
        _ =>
          match @env.get_env_var("VISUAL") {
            Some(cmd) if cmd.trim().to_owned().length() > 0 => Some(cmd)
            _ =>
              match @env.get_env_var("EDITOR") {
                Some(cmd) if cmd.trim().to_owned().length() > 0 => Some(cmd)
                _ => None
              }
          }
      }
  }
}

///|
fn resolve_commit_editor() -> String? {
  match @env.get_env_var("GIT_EDITOR") {
    Some(cmd) if cmd.trim().to_owned().length() > 0 => Some(cmd)
    _ =>
      match @env.get_env_var("VISUAL") {
        Some(cmd) if cmd.trim().to_owned().length() > 0 => Some(cmd)
        _ =>
          match @env.get_env_var("EDITOR") {
            Some(cmd) if cmd.trim().to_owned().length() > 0 => Some(cmd)
            _ => None
          }
      }
  }
}

///|
async fn run_editor_on_path(editor_cmd : String, path : String) -> Int32 {
  let command = editor_cmd.trim().to_owned()
  if command.length() == 0 {
    return 1
  }
  @process.run(
    "/bin/sh",
    ["-c", command + " \"$1\"", "sh", path],
    inherit_env=true,
  ).exit_code
}

///|
async fn default_rebase_todo_editor(todo_path : String) -> Bool raise Error {
  guard resolve_sequence_editor() is Some(editor_cmd) else { return false }
  let code = run_editor_on_path(editor_cmd, todo_path)
  if code != 0 {
    raise @bitcore.GitError::InvalidObject(
      "rebase todo editor failed with exit code \{code}",
    )
  }
  true
}

///|
fn commit_edit_buffer_template(initial_message : String?) -> String {
  let sb = StringBuilder()
  match initial_message {
    Some(msg) => {
      sb.write_string(msg)
      if !msg.has_suffix("\n") {
        sb.write_string("\n")
      }
      sb.write_string("\n")
    }
    None => ()
  }
  sb.write_string("# Please enter the commit message for your changes.\n")
  sb.write_string("# Lines starting with '#' will be ignored.\n")
  sb.to_string()
}

///|
fn normalize_commit_edit_buffer(content : String) -> String? {
  let lines = content.split("\n")
  let kept : Array[String] = []
  for line_view in lines {
    let line = line_view.to_owned()
    if line.has_prefix("#") {
      continue
    }
    kept.push(line)
  }
  let mut start = 0
  while start < kept.length() && kept[start].trim().to_owned().length() == 0 {
    start += 1
  }
  if start >= kept.length() {
    return None
  }
  let mut end = kept.length() - 1
  while end >= start && kept[end].trim().to_owned().length() == 0 {
    end -= 1
  }
  let sb = StringBuilder()
  for i = start; i <= end; i = i + 1 {
    if i > start {
      sb.write_string("\n")
    }
    sb.write_string(kept[i])
  }
  let msg = sb.to_string()
  if msg.trim().to_owned().length() == 0 {
    None
  } else {
    Some(msg)
  }
}

///|
async fn default_commit_message_editor(path : String) -> Bool raise Error {
  guard resolve_commit_editor() is Some(editor_cmd) else { return false }
  let code = run_editor_on_path(editor_cmd, path)
  if code != 0 {
    raise @bitcore.GitError::InvalidObject(
      "commit message editor failed with exit code \{code}",
    )
  }
  true
}

///|
async fn read_commit_message_from_editor(
  fs : OsFs,
  root : String,
  initial_message~ : String? = None,
  allow_empty_message~ : Bool = false,
  editor~ : (async (String) -> Bool raise Error)? = None,
) -> String? raise Error {
  let git_dir = resolve_git_dir(fs, root)
  let path = git_dir + "/COMMIT_EDITMSG"
  fs.write_string(path, commit_edit_buffer_template(initial_message))
  let edited = match editor {
    Some(edit) => edit(path)
    None => default_commit_message_editor(path)
  }
  if !edited {
    return None
  }
  guard fs.is_file(path) else { return None }
  let content = decode_bytes(fs.read_file(path))
  match normalize_commit_edit_buffer(content) {
    Some(msg) => Some(msg)
    None => if allow_empty_message { Some("") } else { None }
  }
}

///|
async fn edit_rebase_todo(
  todo_path : String,
  editor~ : (async (String) -> Bool noraise)? = None,
) -> Bool raise Error {
  match editor {
    Some(edit) => edit(todo_path)
    None => default_rebase_todo_editor(todo_path)
  }
}
