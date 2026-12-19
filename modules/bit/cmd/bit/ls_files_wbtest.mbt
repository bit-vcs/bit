///|
test "ls-files: no wildcard filter matches exact path" {
  assert_true(ls_files_matches_filters("a.txt", ["a.txt"]))
  assert_true(!ls_files_matches_filters("dir/b.txt", ["a.txt"]))
}

///|
test "submodule: validate_submodule_entry accepts ordinary entries" {
  assert_true(validate_submodule_entry("sub", "sub", "https://example.com/r"))
  assert_true(
    validate_submodule_entry("plugin", "plugins/a", "git@example.com:x/y"),
  )
  // Slash IS allowed in the name (matches the path), as git does.
  assert_true(validate_submodule_entry("a/b/c", "a/b/c", "https://x/r"))
  // But traversal patterns inside the name are still rejected.
  assert_true(!validate_submodule_entry("a/./b", "x", "https://x/r"))
  assert_true(!validate_submodule_entry("a/../b", "x", "https://x/r"))
  assert_true(!validate_submodule_entry("a/..", "x", "https://x/r"))
}

///|
test "submodule: validate_submodule_entry rejects hostile names" {
  assert_true(!validate_submodule_entry("", "x", "https://x/r"))
  assert_true(!validate_submodule_entry("..", "x", "https://x/r"))
  // Embedded NUL — built up from chars to avoid a literal NUL in the
  // source file (some toolchains refuse NULs in `.mbt` source).
  let nul_char : Int32 = 0
  let nul_name = "a" + nul_char.unsafe_to_char().to_string() + "b"
  assert_true(!validate_submodule_entry(nul_name, "x", "https://x/r"))
  // embedded newline
  assert_true(!validate_submodule_entry("a\nb", "x", "https://x/r"))
}

///|
test "submodule: validate_submodule_entry rejects hostile paths" {
  // path traversal
  assert_true(!validate_submodule_entry("e", "../escape", "https://x/r"))
  assert_true(!validate_submodule_entry("e", "a/../b", "https://x/r"))
  // absolute path
  assert_true(!validate_submodule_entry("e", "/etc/passwd", "https://x/r"))
  // .git segment (case-insensitive)
  assert_true(!validate_submodule_entry("e", ".git/hooks/x", "https://x/r"))
  assert_true(!validate_submodule_entry("e", "a/.GIT/b", "https://x/r"))
  assert_true(!validate_submodule_entry("e", "a/.GiT/b", "https://x/r"))
  // empty
  assert_true(!validate_submodule_entry("e", "", "https://x/r"))
}

///|
test "submodule: validate_submodule_entry rejects hostile urls" {
  // arg injection
  assert_true(!validate_submodule_entry("e", "p", "--upload-pack=evil"))
  assert_true(!validate_submodule_entry("e", "p", "-oProxyCommand=x"))
  // git-remote-ext RCE surface
  assert_true(!validate_submodule_entry("e", "p", "ext::x"))
}

///|
test "ls-files: directory prefix filter works" {
  assert_true(ls_files_matches_filters("dir/a.txt", ["dir"]))
  assert_true(!ls_files_matches_filters("other.txt", ["dir"]))
}

///|
test "ls-files: trailing slash filter matches directory output" {
  assert_true(ls_files_matches_filters("untracked/deep/", ["untracked/deep/"]))
  assert_true(
    ls_files_matches_filters("partially_tracked/untracked_dir/", [
      "partially_tracked/",
    ]),
  )
}

///|
test "ls-files: wildcard directory filter matches directory output" {
  assert_true(ls_files_matches_filters("untracked/deep/", ["untracked/?*"]))
}

///|
test "ls-files: wildcard prefix filter" {
  let long_name = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  assert_true(ls_files_matches_filters(long_name, ["a*"]))
  assert_true(!ls_files_matches_filters("b.txt", ["a*"]))
}

///|
test "ls-files: normalize keeps wildcard filter as-is" {
  @test.assert_eq(normalize_ls_tree_filters(["a*"], ""), ["a*"])
}

///|
test "ls-files: absolute filter inside repo becomes repo-relative" {
  @test.assert_eq(
    normalize_ls_files_filters(["/repo/subs/link"], "subs", "/repo"),
    ["subs/link"],
  )
}

///|
test "ls-files: absolute filter outside repo stays absolute" {
  @test.assert_eq(
    normalize_ls_files_filters(["/outside/link"], "subs", "/repo"),
    ["/outside/link"],
  )
}

///|
test "ls-files: normalize preserves pathspec magic" {
  @test.assert_eq(
    normalize_ls_files_filters([":(exclude)../submodule"], "b", "/repo"),
    [":(exclude)submodule"],
  )
}

///|
test "ls-files: wildcard filter matches index scan" {
  let entries = [ls_files_entry("a_long_path.txt"), ls_files_entry("other.txt")]
  assert_true(
    entries
    .iter()
    .any(fn(entry) { ls_files_pathspec_matches(entry.path, "a*") }),
  )
  assert_true(
    !entries
    .iter()
    .any(fn(entry) { ls_files_pathspec_matches(entry.path, "b*") }),
  )
}

///|
test "ls-files: icase pathspec matches case-insensitively" {
  assert_true(ls_files_matches_filters("submodule/f.TXT", [":(icase)*.txt"]))
  assert_true(
    ls_files_matches_filters("submodule/subsub/e.txt", [":(icase)*.txt"]),
  )
}

///|
test "ls-files: exclude pathspec removes matching entries" {
  let filters = [":(icase)*.txt", ":(exclude)submodule/subsub/*"]
  assert_true(ls_files_matches_filters("submodule/g.txt", filters))
  assert_true(!ls_files_matches_filters("submodule/subsub/e.txt", filters))
}

///|
test "ls-files: compare directory and file suffix order" {
  assert_true(ls_files_compare_paths("path2-junk", "path2/") < 0)
  assert_true(ls_files_compare_paths("path2/", "path4/") < 0)
}

///|
test "ls-files: display path relativizes sibling and parent paths" {
  @test.assert_eq(make_display_path("top/x", "top/sub"), "../x")
  @test.assert_eq(
    make_display_path("never-mind-me", "top/sub"),
    "../../never-mind-me",
  )
  @test.assert_eq(make_display_path("top/dir/", "top/sub"), "../dir/")
}

///|
test "ls-files: cwd prefix falls back to PWD when shim pwd is absent" {
  let prev_shim_pwd = @env.get_env_var("GIT_SHIM_PWD")
  let prev_pwd = @env.get_env_var("PWD")
  @env.unset_env_var("GIT_SHIM_PWD")
  @env.set_env_var("PWD", "/repo/sub")
  @test.assert_eq(compute_cwd_prefix("/repo"), "sub")
  match prev_shim_pwd {
    Some(value) => @env.set_env_var("GIT_SHIM_PWD", value)
    None => @env.unset_env_var("GIT_SHIM_PWD")
  }
  match prev_pwd {
    Some(value) => @env.set_env_var("PWD", value)
    None => @env.unset_env_var("PWD")
  }
}

///|
test "ls-files: untracked directory compression" {
  assert_true(ls_files_is_within_untracked_dir("untracked/deep", ["untracked"]))
  assert_true(
    ls_files_is_within_untracked_dir("partially_tracked/untracked/file.txt", [
      "partially_tracked/untracked",
    ]),
  )
  assert_true(
    !ls_files_is_within_untracked_dir("partially_tracked/tracked.txt", [
      "partially_tracked/untracked",
    ]),
  )
}

///|
test "ls-files: has matching file under directory" {
  let files = ["src/main.rs", "src/lib/main.rs", "readme.md"]
  let untracked : Map[String, Bool] = { "src/main.rs": true, "readme.md": true }
  assert_true(ls_files_has_matching_file("src", files, untracked))
  assert_true(!ls_files_has_matching_file("tests", files, untracked))
}

///|
fn ls_files_entry(path : String) -> @bitlib.IndexEntry {
  @bitlib.IndexEntry::new(
    path,
    @bitcore.ObjectId::new(FixedArray::make(20, b'\x00')),
    0,
    0,
  )
}
