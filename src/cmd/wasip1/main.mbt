// SPDX-License-Identifier: Apache-2.0
// Copyright (C) 2026 bit contributors

///|
priv struct Repo {
  root : String
  bare : Bool
  git_dir : String
  common_dir : String
  cwd : String
  fs : WasiFs
  env : Map[String, String]
}

///|
#derive(Debug)
priv suberror Usage {
  Usage(String)
}

///|
let help : String =
  #|usage: bit.wasm [-C DIR] <command> [args]
  #|  init [-b BRANCH] [DIR]             add [-A | PATH...]
  #|  status [-s | --porcelain]          commit [-a] -m MESSAGE
  #|  log [--oneline] [-n N]             diff [--cached | --stat | LEFT RIGHT]
  #|  show [REV]                         branch [NAME [START] | -d NAME]
  #|  switch [-c] BRANCH                 checkout [-b] REF
  #|  restore PATH...                   reset [--soft | --mixed | --hard] [REV]
  #|  merge REV                          merge-base LEFT RIGHT
  #|  tag [NAME [REV] | -d NAME]          rm [--cached | -r | -f] PATH...
  #|  mv SOURCE DEST                      config [--get] SECTION.KEY [VALUE]
  #|  remote [-v | add NAME URL | get-url NAME]
  #|  rev-parse REV                       cat-file (-p | -t | -s | -e) REV
  #|  ls-files                            ls-tree REV
  #|  show-ref                            hash-object [-w] FILE
  #|  stash [list | push | pop | apply | drop]
  #|  clone LOCAL_PATH [DIR]             fetch [REMOTE]
  #|  pull [REMOTE [BRANCH]]             push [REMOTE [BRANCH]]
  #|  index-pack -o INDEX PACK
  #|

///|
fn write_output(fd : @wasi.Fd, bytes : Bytes) -> Unit raise @wasi.Errno {
  let mut offset = 0
  while offset < bytes.length() {
    let @wasi.Size(count) = fd.fd_write([bytes[offset:]])
    let written = count.reinterpret_as_int()
    if written == 0 {
      raise @wasi.Errno::IO
    }
    offset += written
  }
}

///|
fn out(text : String) -> Unit raise @wasi.Errno {
  write_output(@wasi.stdout, @utf8.encode(text))
}

///|
fn line(text : String) -> Unit raise @wasi.Errno {
  out(text + "\n")
}

///|
fn lines(items : Array[String]) -> Unit raise @wasi.Errno {
  if items.length() > 0 {
    line(items.join("\n"))
  }
}

///|
fn fail(message : String) -> Unit raise Usage {
  raise Usage(message)
}

///|
fn absolute(cwd : String, path : String) -> String {
  @git.rev_parse_normalize_path(
    if path.has_prefix("/") {
      path
    } else {
      @repo.join_path(cwd, path)
    },
  )
}

///|
fn repo_at(root : String, env : Map[String, String], cwd : String) -> Repo? {
  let fs = WasiFs(())
  @git.detect_git_dir(fs, root).map(fn(pair) {
    let (git_dir, bare) = pair
    {
      root,
      bare,
      git_dir,
      common_dir: @git.resolve_common_git_dir(fs, git_dir),
      cwd,
      fs,
      env,
    }
  })
}

///|
fn find_repo(cwd : String, env : Map[String, String]) -> Repo raise {
  if env.contains("GIT_DIR") || env.contains("GIT_WORK_TREE") {
    fail("GIT_DIR and GIT_WORK_TREE are unsupported. Use -C DIR.")
  }
  let mut root = cwd
  while true {
    match repo_at(root, env, cwd) {
      Some(repo) => return repo
      None => ()
    }
    if root == "/" {
      raise @object.GitError::IoError("not a Git repository")
    }
    root = @repo.parent_dir(root)
  }
  abort("unreachable")
}

///|
fn worktree_paths(
  repo : Repo,
  args : ArrayView[String],
) -> Array[String] raise Usage {
  let paths : Array[String] = []
  let mut literal = false
  for arg in args {
    if !literal && arg == "--" {
      literal = true
      continue
    }
    if !literal && arg.has_prefix("-") {
      raise Usage("unsupported path option: " + arg)
    }
    let path = absolute(repo.cwd, arg)
    let prefix = if repo.root == "/" { "/" } else { repo.root + "/" }
    if path == repo.root {
      paths.push(".")
    } else if path.has_prefix(prefix) {
      paths.push(path[prefix.length():].to_owned())
    } else {
      raise Usage("path is outside the worktree: " + arg)
    }
  }
  guard paths.length() > 0 else { raise Usage("expected a path") }
  paths
}

///|
fn object_id(repo : Repo, revision : String) -> @object.ObjectId raise {
  match @git.rev_parse(repo.fs, repo.git_dir, revision) {
    Some(id) => id
    None =>
      raise @object.GitError::InvalidObject("unknown revision: " + revision)
  }
}

///|
fn read_object(repo : Repo, revision : String) -> @object.PackObject raise {
  let id = object_id(repo, revision)
  let db = @git.ObjectDb::load(repo.fs, repo.common_dir)
  match db.get(repo.fs, id) {
    Some(obj) => obj
    None =>
      raise @object.GitError::InvalidObject("missing object: " + id.to_hex())
  }
}

///|
fn now() -> Int64 raise @wasi.Errno {
  let @wasi.TimeStamp(ns) = @wasi.ClockId::RealTime.clock_time_get(
    @wasi.TimeStamp(1UL),
  )
  (ns / 1_000_000_000UL).reinterpret_as_int64()
}

///|
fn identity(repo : Repo, role : String) -> String raise {
  let name = repo.env
    .get("GIT_" + role + "_NAME")
    .unwrap_or_else(() => identity_config(repo, "user.name"))
  let email = repo.env
    .get("GIT_" + role + "_EMAIL")
    .unwrap_or_else(() => identity_config(repo, "user.email"))
  if name == "" || email == "" {
    raise Usage(
      "set user.name and user.email, or GIT_" +
      role +
      "_NAME and GIT_" +
      role +
      "_EMAIL",
    )
  }
  if name.contains("\n") ||
    name.contains("\r") ||
    email.contains("\n") ||
    email.contains("\r") ||
    name.contains("<") ||
    name.contains(">") ||
    email.contains("<") ||
    email.contains(">") {
    raise Usage("invalid Git identity")
  }
  name + " <" + email + ">"
}

///|
fn init_repository(cwd : String, args : ArrayView[String]) -> Unit raise {
  let (bare, branch, path) = match args {
    [] => (false, "main", ".")
    ["--bare"] => (true, "main", ".")
    ["--bare", path] => (true, "main", path)
    ["-b" | "--initial-branch", branch] => (false, branch, ".")
    ["-b" | "--initial-branch", branch, path] => (false, branch, path)
    [path] if !path.has_prefix("-") => (false, "main", path)
    _ => raise Usage("usage: init [--bare | -b BRANCH] [DIR]")
  }
  @object.ensure_valid_remote_refname("refs/heads/" + branch)
  let root = absolute(cwd, path)
  let fs = WasiFs(())
  let is_reinit = @git.detect_git_dir(fs, root) is Some(_)
  @git.init_repo_with_options_with_repo_fs(fs, fs, root, {
    ..@git.InitOptions::new(),
    default_branch: branch,
    bare,
    is_reinit,
  })
  let git_dir = if bare { root } else { @repo.join_path(root, ".git") }
  if !is_reinit {
    set_config(git_dir, "core.filemode", "false")
  }
  line("Initialized Git repository in " + git_dir)
}

///|
async fn run_repo(
  repo : Repo,
  command : String,
  args : ArrayView[String],
) -> Unit {
  let { fs, root, git_dir, common_dir, cwd, .. } = repo
  if repo.bare &&
    [
      "add", "status", "commit", "diff", "switch", "checkout", "restore", "reset",
      "merge", "pull", "ls-files", "mv", "rm", "stash",
    ].contains(command) {
    fail(command + " requires a worktree")
  }
  match (command, args) {
    ("add", ["-A" | "--all"]) => @git.add_paths(fs, fs, root, ["."])
    ("add", _) => @git.add_paths(fs, fs, root, worktree_paths(repo, args))
    ("status", []) => out(@git.status_text(fs, root))
    ("status", ["--short" | "--porcelain" | "-s"]) =>
      lines(@git.status_porcelain(fs, root))
    ("commit", ["-m", message] | ["-am", message] | ["-a", "-m", message]) => {
      let author = identity(repo, "AUTHOR")
      let committer = identity(repo, "COMMITTER")
      if args[0] != "-m" {
        let paths = @git.read_index_entries(fs, git_dir).map(entry => entry.path)
        @git.add_paths(fs, fs, root, paths)
      }
      let id = @git.commit(fs, fs, root, message, author, now(), committer~)
      line(id.to_hex())
    }
    ("log", _) => show_log(repo, args)
    ("diff", _) => show_diff(repo, args)
    ("show", []) => show_commit(repo, "HEAD")
    ("show", [revision]) => show_commit(repo, revision)
    ("branch", []) => lines(@git.list_branches_text(fs, common_dir))
    ("branch", ["-d", name]) => @git.delete_branch(fs, fs, root, name)
    ("branch", ["-D", name]) =>
      @git.delete_branch(fs, fs, root, name, force=true)
    ("branch", [name]) if !name.has_prefix("-") =>
      @git.create_branch(fs, fs, root, name)
    ("branch", [name, start]) if !name.has_prefix("-") =>
      @git.create_branch(fs, fs, root, name, start_point=Some(start))
    ("switch", ["-c", name]) | ("checkout", ["-b", name]) =>
      @git.switch_branch(fs, fs, root, name, create=true)
    ("switch", [name]) if !name.has_prefix("-") =>
      @git.switch_branch(fs, fs, root, name)
    ("checkout", ["--detach", revision]) =>
      @git.checkout(
        fs,
        fs,
        root,
        revision,
        detach=true,
        keep_local_changes=true,
      )
      |> ignore
    ("checkout", ["--", .. path]) =>
      @git.restore_paths(fs, fs, root, worktree_paths(repo, path))
    ("checkout", [revision]) if !revision.has_prefix("-") =>
      @git.checkout(fs, fs, root, revision, keep_local_changes=true) |> ignore
    ("restore", _) =>
      @git.restore_paths(fs, fs, root, worktree_paths(repo, args))
    ("reset", _) => reset(repo, args)
    ("merge", [revision]) => merge_revision(repo, revision)
    ("merge-base", [left, right]) => {
      let db = @git.ObjectDb::load(fs, common_dir)
      match
        @git.merge_base_all(
          db,
          fs,
          object_id(repo, left),
          object_id(repo, right),
        ) {
        [id, ..] => line(id.to_hex())
        [] => @wasi.proc_exit(1)
      }
    }
    ("tag", []) => lines(@git.list_tags(fs, common_dir))
    ("tag", ["-d", name]) => @git.delete_tag(fs, fs, common_dir, name)
    ("tag", [name]) if !name.has_prefix("-") =>
      @git.create_lightweight_tag(
        fs,
        fs,
        common_dir,
        name,
        object_id(repo, "HEAD"),
      )
    ("tag", [name, rev]) if !name.has_prefix("-") =>
      @git.create_lightweight_tag(
        fs,
        fs,
        common_dir,
        name,
        object_id(repo, rev),
      )
    ("rm", _) => remove_paths(repo, args)
    ("mv", [source, dest]) => {
      let paths = worktree_paths(repo, [source, dest][:])
      @git.mv_path(fs, fs, root, paths[0], paths[1])
    }
    ("config", ["--local", .. args]) =>
      run_config(@repo.join_path(common_dir, "config"), args)
    ("config", _) => run_config(@repo.join_path(common_dir, "config"), args)
    ("remote", []) => lines(@git.list_remotes(fs, common_dir))
    ("remote", ["-v"]) =>
      for (name, url) in @git.list_remotes_verbose(fs, common_dir) {
        line(name + "\t" + url)
      }
    ("remote", ["get-url", name]) =>
      match @git.get_remote_url(fs, common_dir, name) {
        Some(url) => line(url)
        None => fail("unknown remote: " + name)
      }
    ("remote", ["add", name, url]) => add_remote(repo, name, url)
    ("fetch", []) => fetch_local(repo, "origin")
    ("fetch", [name]) => fetch_local(repo, name)
    ("pull", []) => pull_local(repo, "origin", current_branch(repo))
    ("pull", [name]) => pull_local(repo, name, current_branch(repo))
    ("pull", [name, branch]) => pull_local(repo, name, branch)
    ("push", []) => push_local(repo, "origin", current_branch(repo))
    ("push", [name]) => push_local(repo, name, current_branch(repo))
    ("push", [name, branch]) => push_local(repo, name, branch)
    ("rev-parse", ["--show-toplevel"]) => line(root)
    ("rev-parse", ["--git-dir"]) => line(git_dir)
    ("rev-parse", [revision] | ["--verify", revision]) =>
      line(object_id(repo, revision).to_hex())
    ("cat-file", ["-p", revision]) => show_object(repo, revision)
    ("cat-file", ["-t", revision]) =>
      line(read_object(repo, revision).obj_type.to_string())
    ("cat-file", ["-s", revision]) =>
      line(read_object(repo, revision).data.length().to_string())
    ("cat-file", ["-e", revision]) => read_object(repo, revision) |> ignore
    ("ls-files", []) =>
      lines(@git.read_index_entries(fs, git_dir).map(entry => entry.path))
    ("ls-tree", [revision]) =>
      print_tree(read_object(repo, revision + "^{tree}"))
    ("show-ref", []) => {
      let refs = @git.list_refs_with_ids(fs, common_dir, None)
      let names = refs.keys().collect()
      names.sort()
      if names.length() == 0 {
        @wasi.proc_exit(1)
      }
      for name in names {
        line(refs[name].to_hex() + " " + name)
      }
    }
    ("hash-object", ["-w", path]) => {
      let algo = @git.repo_hash_algorithm(fs, common_dir)
      line(
        @git.write_loose_object(
          fs,
          common_dir,
          Blob,
          read_bytes(absolute(cwd, path)),
          algo~,
        ).to_hex(),
      )
    }
    ("stash", _) => run_stash(repo, args)
    _ => fail("unsupported arguments for " + command + ". See --help.")
  }
}

///|
async fn run(argv : Array[String], env : Map[String, String]) -> Unit {
  let mut cwd = env.get("PWD").unwrap_or("/")
  if !cwd.has_prefix("/") {
    fail("PWD must be an absolute directory")
  }
  let mut i = 1
  while i < argv.length() && argv[i] == "-C" {
    if i + 1 >= argv.length() {
      fail("expected a directory after -C")
    }
    cwd = absolute(cwd, argv[i + 1])
    if !@types.RepoFileSystem::is_dir(WasiFs(()), cwd) {
      fail("no such directory: " + cwd)
    }
    i += 2
  }
  install_io(cwd, env)
  match argv[i:] {
    [] | ["--help" | "-h" | "help"] => out(help)
    ["--version" | "version"] => line("bit version 0.50.0 (WASI)")
    ["init", .. args] => init_repository(cwd, args)
    ["clone", .. args] => clone_local(cwd, env, args)
    ["config", "--global", .. args] =>
      run_config(global_config_path(cwd, env), args)
    ["hash-object", path] if !path.has_prefix("-") =>
      line(
        @object.hash_object_content(Blob, read_bytes(absolute(cwd, path))).to_hex(),
      )
    ["index-pack", "-o", output, input] => index_pack(cwd, output, input)
    [command, .. args] => run_repo(find_repo(cwd, env), command, args)
  }
}

///|
fn main {
  @wasi_async.with_event_loop(async fn(_) {
    run(@wasi.args_get(), Map::from_array(@wasi.environ_get()))
  }) catch {
    error => {
      let (message, code) = match error {
        Usage(message) => (message, 2U)
        _ => (@debug.to_string(error), 1U)
      }
      write_output(@wasi.stderr, @utf8.encode("bit: " + message + "\n")) catch {
        _ => ()
      }
      @wasi.proc_exit(code)
    }
  }
}
