// SPDX-License-Identifier: Apache-2.0
// Copyright (C) 2026 bit contributors

///|
fn show_log(repo : Repo, args : ArrayView[String]) -> Unit raise {
  let mut oneline = false
  let mut count = 100
  let mut i = 0
  while i < args.length() {
    match args[i] {
      "--oneline" => oneline = true
      "-n" if i + 1 < args.length() => {
        i += 1
        count = @string.parse_int(args[i])
      }
      option if option.has_prefix("-") && option.length() > 1 =>
        count = @string.parse_int(option[1:].to_owned())
      _ => fail("usage: log [--oneline] [-n N]")
    }
    i += 1
  }
  if count < 0 {
    fail("log count must be non-negative")
  }
  if oneline {
    lines(@git.log_head_oneline(repo.fs, repo.git_dir, max_count=count))
  } else {
    for entry in @git.log_head(repo.fs, repo.git_dir, max_count=count) {
      line("commit " + entry.id.to_hex())
      line("Author: " + entry.author)
      line("")
      line("    " + entry.message)
      for body_line in entry.body_lines {
        line("    " + body_line)
      }
      line("")
    }
  }
}

///|
async fn show_diff(repo : Repo, args : ArrayView[String]) -> Unit {
  let mut cached = false
  let mut stat = false
  let revisions : Array[String] = []
  for arg in args {
    match arg {
      "--cached" | "--staged" => cached = true
      "--stat" => stat = true
      _ if arg.has_prefix("-") => fail("unsupported diff option: " + arg)
      _ => revisions.push(arg)
    }
  }
  let files = match (cached, revisions) {
    (true, []) => @git.diff_index(repo.fs, repo.root)
    (false, []) => @git.diff_worktree(repo.fs, repo.root)
    (false, [left, right]) =>
      @git.diff_trees(
        repo.fs,
        repo.common_dir,
        Some(object_id(repo, left + "^{tree}")),
        object_id(repo, right + "^{tree}"),
      )
    _ => raise Usage("usage: diff [--stat] [--cached | LEFT RIGHT]")
  }
  lines(if stat { @git.diff_stat(files) } else { @git.diff_text(files) })
}

///|
fn print_tree(obj : @object.PackObject) -> Unit raise {
  if obj.obj_type != Tree {
    fail("expected a tree")
  }
  for entry in @core.parse_tree(obj.data) {
    let mode = if entry.mode == "40000" { "040000" } else { entry.mode }
    let kind = match mode {
      "040000" => "tree"
      "160000" => "commit"
      _ => "blob"
    }
    line(mode + " " + kind + " " + entry.id.to_hex() + "\t" + entry.name)
  }
}

///|
fn show_object(repo : Repo, revision : String) -> Unit raise {
  let obj = read_object(repo, revision)
  if obj.obj_type == Tree {
    print_tree(obj)
  } else {
    write_output(@wasi.stdout, obj.data)
  }
}

///|
fn reset(repo : Repo, args : ArrayView[String]) -> Unit raise {
  let (mode, revision) = match args {
    [] => (@git.ResetMode::Mixed, "HEAD")
    ["--soft"] => (@git.ResetMode::Soft, "HEAD")
    ["--mixed"] => (@git.ResetMode::Mixed, "HEAD")
    ["--hard"] => (@git.ResetMode::Hard, "HEAD")
    ["--soft", revision] => (@git.ResetMode::Soft, revision)
    ["--mixed", revision] => (@git.ResetMode::Mixed, revision)
    ["--hard", revision] => (@git.ResetMode::Hard, revision)
    [revision] if !revision.has_prefix("-") => (@git.ResetMode::Mixed, revision)
    _ => raise Usage("usage: reset [--soft | --mixed | --hard] [REV]")
  }
  @git.reset(repo.fs, repo.fs, repo.root, revision, mode) |> ignore
}

///|
fn remove_paths(repo : Repo, args : ArrayView[String]) -> Unit raise {
  let mut cached = false
  let mut recursive = false
  let mut force = false
  let mut i = 0
  while i < args.length() {
    match args[i] {
      "--cached" => cached = true
      "-r" => recursive = true
      "-f" | "--force" => force = true
      _ => break
    }
    i += 1
  }
  @git.rm_paths(
    repo.fs,
    repo.fs,
    repo.root,
    worktree_paths(repo, args[i:]),
    cached~,
    recursive~,
    force~,
  )
}

///|
fn config_key(key : String) -> (String, String) raise Usage {
  let parts = key.to_lower().split(".").collect()
  if parts is [section, name] && section.length() > 0 && name.length() > 0 {
    for part in parts {
      for c in part {
        if !((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-') {
          raise Usage("invalid config key: " + key)
        }
      }
    }
    (section.to_owned(), name.to_owned())
  } else {
    raise Usage("expected a section.key config key")
  }
}

///|
fn global_config_path(
  cwd : String,
  env : Map[String, String],
) -> String raise Usage {
  match (env.get("GIT_CONFIG_GLOBAL"), env.get("HOME")) {
    (Some(path), _) => absolute(cwd, path)
    (None, Some(home)) if home.has_prefix("/") =>
      @repo.join_path(home, ".gitconfig")
    _ => raise Usage("set HOME or GIT_CONFIG_GLOBAL")
  }
}

///|
fn file_config(path : String, key : String) -> String? {
  let fs = WasiFs(())
  if !@types.RepoFileSystem::is_file(fs, path) {
    return None
  }
  let bytes = read_bytes(path) catch { _ => return None }
  @config.get_config_value_from_content(
    @utf8.decode_lossy(bytes[:]),
    key,
    None,
    false,
  )
}

///|
fn identity_config(repo : Repo, key : String) -> String {
  match file_config(@repo.join_path(repo.common_dir, "config"), key) {
    Some(value) => value
    None => {
      let path = global_config_path(repo.cwd, repo.env) catch { _ => return "" }
      file_config(path, key).unwrap_or("")
    }
  }
}

///|
fn set_config_file(path : String, key : String, value : String) -> Unit raise {
  let (section, name) = config_key(key)
  if value.contains("\u0000") || value.contains("\r") {
    fail("unsupported character in config value")
  }
  write_locked(path, () => {
    let content = read_bytes(path) catch {
      @wasi.Errno::Noent => @utf8.encode("")
      err => raise err
    }
    let blocks = @git.parse_config_blocks(@utf8.decode_lossy(content[:]))
    let mut target : @git.ConfigBlock? = None
    for block in blocks {
      if block.section == Some(section) && block.name is None {
        block.lines = block.lines.filter(line => {
          !(@git.parse_config_kv(line) is Some((k, _)) && k == name)
        })
        target = Some(block)
      }
    }
    let line = "\t" + name + " = " + @config.encode_config_value(value)
    match target {
      Some(block) => block.lines.push(line)
      None =>
        blocks.push({
          header: Some("[" + section + "]"),
          section: Some(section),
          name: None,
          lines: [line],
        })
    }
    @utf8.encode(@git.render_config_blocks(blocks))
  })
}

///|
fn set_config(git_dir : String, key : String, value : String) -> Unit raise {
  set_config_file(@repo.join_path(git_dir, "config"), key, value)
}

///|
fn run_config(path : String, args : ArrayView[String]) -> Unit raise {
  match args {
    ["--get", key] | [key] =>
      match file_config(path, key) {
        Some(value) => line(value)
        None => @wasi.proc_exit(1)
      }
    [key, value] => set_config_file(path, key, value)
    _ => fail("usage: config [--global | --local] [--get] SECTION.KEY [VALUE]")
  }
}

///|
fn add_remote(repo : Repo, name : String, url : String) -> Unit raise {
  guard @git.is_valid_remote_name(name) else {
    raise Usage("invalid remote name: " + name)
  }
  if @git.get_remote_url(repo.fs, repo.common_dir, name) is Some(_) {
    fail("remote already exists: " + name)
  }
  if url.contains("\n") ||
    url.contains("\r") ||
    url.contains("\u0000") ||
    name.contains("\"") {
    fail("invalid remote URL")
  }
  let fs = repo.fs
  @git.set_config_key(fs, fs, repo.common_dir, "remote", name, "url", url)
  @git.set_config_key(
    fs,
    fs,
    repo.common_dir,
    "remote",
    name,
    "fetch",
    "+refs/heads/*:refs/remotes/" + name + "/*",
  )
}

///|
fn index_pack(cwd : String, output : String, input : String) -> Unit raise {
  let output = absolute(cwd, output)
  let input = absolute(cwd, input)
  if output == input {
    fail("index and pack paths must be different")
  }
  let bytes = read_bytes(input)
  let index = @pack.build_pack_index(bytes)
  write_locked(output, () => index)
  line(@object.ObjectId::from_bytes_at(bytes, bytes.length() - 20).to_hex())
}

///|
fn merge_revision(
  repo : Repo,
  revision : String,
  fast_forward_only~ : Bool = false,
) -> Unit raise {
  let id = object_id(repo, revision)
  let author = if fast_forward_only { "" } else { identity(repo, "AUTHOR") }
  let result = @git.merge(
    repo.fs,
    repo.fs,
    repo.root,
    id,
    "Merge " + revision,
    author,
    now(),
  )
  match result.status {
    AlreadyUpToDate => line("Already up to date.")
    FastForward => line("Fast-forward")
    Merged => line("Merge made.")
    Conflicted => {
      lines(result.conflicts.map(path => "CONFLICT: " + path))
      @wasi.proc_exit(1)
    }
  }
}

///|
fn show_commit(repo : Repo, revision : String) -> Unit raise {
  let obj = read_object(repo, revision)
  match obj.obj_type {
    Commit => {
      let info = @core.parse_commit(obj.data)
      line("commit " + obj.id.to_hex())
      write_output(@wasi.stdout, obj.data)
      let parent_tree = info.parents
        .get(0)
        .map(parent => object_id(repo, parent.to_hex() + "^{tree}"))
      lines(
        @git.diff_text(
          @git.diff_trees(repo.fs, repo.common_dir, parent_tree, info.tree),
        ),
      )
    }
    Tree => print_tree(obj)
    _ => write_output(@wasi.stdout, obj.data)
  }
}

///|
async fn run_stash(repo : Repo, args : ArrayView[String]) -> Unit {
  let { fs, root, common_dir, .. } = repo
  match args {
    ["list"] =>
      for i, entry in @git.stash_list(fs, common_dir) {
        line("stash@{" + i.to_string() + "}: " + entry.message)
      }
    [] | ["push"] | ["push", "-u"] | ["push", "-m", _] => {
      let message = if args is ["push", "-m", message] {
        message
      } else {
        "WIP"
      }
      let include_untracked = args is ["push", "-u"]
      let author = identity(repo, "AUTHOR")
      match
        @git.stash_push(
          fs,
          fs,
          root,
          message,
          author,
          now(),
          include_untracked~,
        ) {
        Some(id) => line("Saved stash " + id.to_hex())
        None => line("No local changes to save")
      }
    }
    ["apply"] => @git.stash_apply(fs, fs, root, 0, false)
    ["pop"] => @git.stash_apply(fs, fs, root, 0, true)
    ["drop"] => @git.stash_drop(fs, fs, root, 0)
    _ =>
      fail("usage: stash [list | push [-m MESSAGE | -u] | pop | apply | drop]")
  }
}
