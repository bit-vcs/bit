///|
fn show_wbtest_zero_id() -> @bitcore.ObjectId {
  @bitcore.ObjectId::new(FixedArray::make(20, b'\x00'))
}

///|
async fn show_wbtest_run_git(
  root : String,
  args : Array[String],
) -> Unit raise Error {
  let proc_result = @process.run(
    "git",
    args[:],
    inherit_env=true,
    cwd=root,
    stdout=Collect,
    stderr=Collect,
  )
  let (code, _, _) = (
    proc_result.exit_code,
    proc_result.stdout_binary(),
    proc_result.stderr_binary(),
  )
  @test.assert_eq(code, 0)
}

///|
async fn show_wbtest_git_stdout(
  root : String,
  args : Array[String],
) -> String raise Error {
  let proc_result = @process.run(
    "git",
    args[:],
    inherit_env=true,
    cwd=root,
    stdout=Collect,
    stderr=Collect,
  )
  let (code, stdout, _) = (
    proc_result.exit_code,
    proc_result.stdout_binary(),
    proc_result.stderr_binary(),
  )
  @test.assert_eq(code, 0)
  @utf8.decode(stdout) catch {
    _ => ""
  }
}

///|
async fn show_wbtest_collect_shim_git_stderr(
  cwd : String,
  args : Array[String],
) -> (Int32, String) raise Error {
  let repo_root = wbtest_resolve_repo_root()
  let shim_git = repo_root + "/tools/git-shim/bin/git"
  let env : Map[String, String] = {
    "SHIM_REAL_GIT": wbtest_resolve_real_git(repo_root),
    "SHIM_REAL_GIT_FALLBACK": "",
    "SHIM_EXEC_PATH": repo_root + "/third_party/git",
    "SHIM_MOON": wbtest_resolve_bit_exe(repo_root),
    "SHIM_CMDS": "show",
    "SHIM_STRICT": "1",
  }
  let git_args : Array[String] = ["-C", cwd]
  for arg in args {
    git_args.push(arg)
  }
  let proc_result = @process.run(
    shim_git,
    git_args[:],
    extra_env=env,
    inherit_env=true,
    stdout=Collect,
    stderr=Collect,
  )
  let (code, _, stderr) = (
    proc_result.exit_code,
    proc_result.stdout_binary(),
    proc_result.stderr_binary(),
  )
  let text = @utf8.decode(stderr) catch { _ => "" }
  (code, text)
}

///|
test "show: render tree lines adds trailing slash for directories" {
  let zero = show_wbtest_zero_id()
  let lines = show_render_tree_lines("HEAD^{tree}", [
    @bitcore.TreeEntry::new("040000", "a", zero),
    @bitcore.TreeEntry::new("100644", "main1.t", zero),
  ])
  let expected =
    #|tree HEAD^{tree}
    #|
    #|a/
    #|main1.t
  @test.assert_eq(lines.join("\n"), expected)
}

///|
test "show: parse tag info reads metadata and message" {
  let zero = show_wbtest_zero_id()
  let text = "object " +
    zero.to_hex() +
    "\ntype commit\ntag annotated\ntagger Test User <test@example.com> 1700000000 +0900\n\nannotated tag\n"
  let data = str_to_bytes(text)
  let info = show_parse_tag_info(data).unwrap()
  @test.assert_eq(info.target, zero)
  @test.assert_eq(info.name, "annotated")
  @test.assert_eq(info.tagger, "Test User <test@example.com>")
  @test.assert_eq(info.timestamp, 1700000000L)
  @test.assert_eq(info.timezone, "+0900")
  @test.assert_eq(info.message, "annotated tag")
}

///|
test "show: parse args detects walk mode and graph flag" {
  let count_opts = show_parse_args(["-2", "main3"])
  assert_true(count_opts.walk_mode)
  @test.assert_eq(count_opts.max_count, 2)
  @test.assert_eq(count_opts.revs, ["main3"])

  let range_opts = show_parse_args(["^side3", "main3"])
  assert_true(range_opts.walk_mode)
  @test.assert_eq(range_opts.range_excludes, ["side3"])
  @test.assert_eq(range_opts.revs, ["main3"])

  let tree_opts = show_parse_args(["main1^{tree}"])
  assert_false(tree_opts.walk_mode)
  @test.assert_eq(tree_opts.revs, ["main1^{tree}"])

  let graph_opts = show_parse_args(["--graph", "HEAD"])
  assert_true(graph_opts.graph_requested)
}

///|
test "show: resolves :path against index entries" {
  let fs = @bitcore.TestFs::new()
  let git_dir = "/repo/.git"
  fs.mkdir_p(git_dir)
  let zero = show_wbtest_zero_id()
  @bitlib.write_index_entries(fs, git_dir, [
    @bitlib.IndexEntry::new("staged-file", zero, 0o100644, 12),
  ])
  @test.assert_eq(
    show_resolve_index_object_id(fs, git_dir, ":staged-file"),
    Some(zero),
  )
  @test.assert_eq(
    show_resolve_index_object_id(fs, git_dir, ":./staged-file"),
    Some(zero),
  )
  @test.assert_eq(show_resolve_index_object_id(fs, git_dir, ":missing"), None)
}

///|
test "show: pretty format uses generic commit formatter" {
  let fs = @bitcore.TestFs::new()
  let git_dir = "/repo/.git"
  fs.mkdir_p(git_dir)
  let db = @bitlib.ObjectDb::load(fs, git_dir)
  let zero = show_wbtest_zero_id()
  let date = format_show_date(1700000000L, "+0900")
  let commit_text = "tree " +
    zero.to_hex() +
    "\nauthor Alice <alice@example.com> 1700000000 +0900\ncommitter Alice <alice@example.com> 1700000000 +0900\n\nsubject\n\nbody line\n"
  let rendered = show_render_commit_block(
    db,
    fs,
    zero,
    str_to_bytes(commit_text),
    [],
    false,
    Some("%an,%ae,%ad%n"),
    true,
    false,
    [],
    GrepPatternType::Basic,
    false,
  ).unwrap()
  let expected = "Alice,alice@example.com,\{date}\n"
  @test.assert_eq(rendered, expected)
}

///|
test "show: pretty format honors body modifiers" {
  let fs = @bitcore.TestFs::new()
  let git_dir = "/repo/.git"
  fs.mkdir_p(git_dir)
  let db = @bitlib.ObjectDb::load(fs, git_dir)
  let zero = show_wbtest_zero_id()
  let commit_text = "tree " +
    zero.to_hex() +
    "\nauthor Alice <alice@example.com> 1700000000 +0900\ncommitter Alice <alice@example.com> 1700000000 +0900\n\nsubject\n\nbody line\n"
  let rendered = show_render_commit_block(
    db,
    fs,
    zero,
    str_to_bytes(commit_text),
    [],
    false,
    Some("%s%+bThanks%n"),
    true,
    false,
    [],
    GrepPatternType::Basic,
    false,
  ).unwrap()
  @test.assert_eq(rendered, "subject\nbody line\nThanks\n")
}

///|
test "show: default commit rendering does not add trailing blank message lines" {
  let fs = @bitcore.TestFs::new()
  let git_dir = "/repo/.git"
  fs.mkdir_p(git_dir)
  let db = @bitlib.ObjectDb::load(fs, git_dir)
  let zero = show_wbtest_zero_id()
  let commit_text = "tree " +
    zero.to_hex() +
    "\nauthor Alice <alice@example.com> 1700000000 +0900\ncommitter Alice <alice@example.com> 1700000000 +0900\n\nsubject\n"
  let rendered = show_render_commit_block(
    db,
    fs,
    zero,
    str_to_bytes(commit_text),
    [],
    false,
    None,
    true,
    false,
    [],
    GrepPatternType::Basic,
    false,
  ).unwrap()
  let expected = "commit 0000000000000000000000000000000000000000\n" +
    "Author: Alice <alice@example.com>\n" +
    "Date:   Wed Nov 15 07:13:20 2023 +0900\n" +
    "\n" +
    "    subject\n\n"
  @test.assert_eq(rendered, expected)
}

///|
test "show: default commit rendering inserts signature after commit line" {
  let fs = @bitcore.TestFs::new()
  let git_dir = "/repo/.git"
  fs.mkdir_p(git_dir)
  let db = @bitlib.ObjectDb::load(fs, git_dir)
  let zero = show_wbtest_zero_id()
  let commit_text = "tree " +
    zero.to_hex() +
    "\nauthor Alice <alice@example.com> 1700000000 +0900\ncommitter Alice <alice@example.com> 1700000000 +0900\n\nsubject\n"
  let rendered = show_render_commit_block(
    db,
    fs,
    zero,
    str_to_bytes(commit_text),
    ["gpg: Good signature from \"Test User <test@example.com>\""],
    false,
    None,
    true,
    false,
    [],
    GrepPatternType::Basic,
    false,
  ).unwrap()
  let expected = "commit 0000000000000000000000000000000000000000\n" +
    "gpg: Good signature from \"Test User <test@example.com>\"\n" +
    "Author: Alice <alice@example.com>\n" +
    "Date:   Wed Nov 15 07:13:20 2023 +0900\n" +
    "\n" +
    "    subject\n\n"
  @test.assert_eq(rendered, expected)
}

///|
test "show: pretty format prefixes signature output" {
  let fs = @bitcore.TestFs::new()
  let git_dir = "/repo/.git"
  fs.mkdir_p(git_dir)
  let db = @bitlib.ObjectDb::load(fs, git_dir)
  let zero = show_wbtest_zero_id()
  let commit_text = "tree " +
    zero.to_hex() +
    "\nauthor Alice <alice@example.com> 1700000000 +0900\ncommitter Alice <alice@example.com> 1700000000 +0900\n\nsubject\n"
  let rendered = show_render_commit_block(
    db,
    fs,
    zero,
    str_to_bytes(commit_text),
    ["gpg: Good signature from \"Test User <test@example.com>\""],
    false,
    Some("%s"),
    true,
    false,
    [],
    GrepPatternType::Basic,
    false,
  ).unwrap()
  @test.assert_eq(
    rendered, "gpg: Good signature from \"Test User <test@example.com>\"\nsubject\n",
  )
}

///|
test "show: reference pretty format handled natively" {
  assert_false(show_requires_real_git(["-s", "--pretty=reference", "HEAD"]))
  assert_false(show_requires_real_git(["--format=reference", "HEAD"]))
  assert_false(show_requires_real_git(["-s", "--pretty=%s", "HEAD"]))
  assert_false(show_requires_real_git(["--show-signature", "HEAD"]))
  assert_true(show_requires_real_git(["--show-signature", "--oneline", "HEAD"]))
  assert_true(show_requires_real_git(["--show-signature", "--graph", "HEAD"]))
  assert_true(
    show_requires_real_git(["--show-signature", "--format=fuller", "HEAD"]),
  )
  assert_false(
    show_requires_real_git(["--show-signature", "--format=%s", "HEAD"]),
  )
  assert_true(show_requires_real_git(["-s", "--pretty=%G?", "HEAD"]))
}

///|
async test "show: command path prints graft deprecation advice and honors config" {
  @bitnative.init_native_io()
  let fs = OsFs::new()
  let root = "/tmp/bit-test-show-grafts-" + get_current_timestamp().to_string()
  cleanup_tree(fs, root)
  fs.mkdir_p(root)
  let repo_dir = root + "/repo"

  show_wbtest_run_git(root, ["init", "--initial-branch=main", "-q", "repo"])
  show_wbtest_run_git(repo_dir, ["config", "user.name", "Test User"])
  show_wbtest_run_git(repo_dir, ["config", "user.email", "test@example.com"])
  fs.write_string(repo_dir + "/a.txt", "first\n")
  show_wbtest_run_git(repo_dir, ["add", "a.txt"])
  show_wbtest_run_git(repo_dir, ["commit", "-q", "-m", "first"])
  fs.write_string(repo_dir + "/a.txt", "first\nsecond\n")
  show_wbtest_run_git(repo_dir, ["commit", "-qam", "second"])

  let head = show_wbtest_git_stdout(repo_dir, ["rev-parse", "HEAD"])
    .trim()
    .to_owned()
  let parent = show_wbtest_git_stdout(repo_dir, ["rev-parse", "HEAD^"])
    .trim()
    .to_owned()
  fs.mkdir_p(repo_dir + "/.git/info")
  fs.write_string(repo_dir + "/.git/info/grafts", head + " " + parent + "\n")

  let (code, stderr) = show_wbtest_collect_shim_git_stderr(repo_dir, [
    "show", "HEAD",
  ])
  @test.assert_eq(code, 0)
  @test.assert_eq(
    stderr,
    show_graft_deprecation_advice_lines().join("\n") + "\n",
  )

  fs.write_string(
    repo_dir + "/.git/config",
    decode_bytes(fs.read_file(repo_dir + "/.git/config")) +
    "\n[advice]\n\tgraftFileDeprecated = false\n",
  )
  let (suppressed_code, suppressed_stderr) = show_wbtest_collect_shim_git_stderr(
    repo_dir,
    ["show", "HEAD"],
  )
  @test.assert_eq(suppressed_code, 0)
  @test.assert_eq(suppressed_stderr, "")

  show_wbtest_run_git(repo_dir, ["config", "log.showsignature", "true"])
  assert_false(show_requires_real_git(["HEAD"], git_dir=repo_dir + "/.git"))
  assert_true(
    show_requires_real_git(["--oneline", "HEAD"], git_dir=repo_dir + "/.git"),
  )
  assert_false(
    show_requires_real_git(
      ["--no-show-signature", "--oneline", "HEAD"],
      git_dir=repo_dir + "/.git",
    ),
  )

  cleanup_tree(fs, root)
}
