///|
test "remote-path: resolve helper URL with absolute local path" {
  let fs = @bit.TestFs::new()
  fs.mkdir_p("/work/server/.git/objects")
  let resolved = @bit_lib.resolve_local_repo_path(
    fs, "/work/client", "testgit::/work/server",
  )
  @test.assert_eq(resolved, Some("/work/server"))
}

///|
test "remote-path: resolve helper URL with relative local path" {
  let fs = @bit.TestFs::new()
  fs.mkdir_p("/work/server/.git/objects")
  let resolved = @bit_lib.resolve_local_repo_path(
    fs, "/work/client", "testgit::../server",
  )
  @test.assert_eq(resolved, Some("/work/server"))
}

///|
test "remote-path: ignore non-local scheme URL" {
  let fs = @bit.TestFs::new()
  let resolved = @bit_lib.resolve_local_repo_path(
    fs, "/work/client", "broken://example.com/repo.git",
  )
  @test.assert_eq(resolved, None)
}

///|
test "remote-path: prefer root-relative resolution for dot-dot path" {
  let fs = @bit.TestFs::new()
  fs.mkdir_p("/work/repo/.git/objects")
  let resolved = @bit_lib.resolve_local_repo_path(
    fs, "/work/repo/testrepo", "..",
  )
  @test.assert_eq(resolved, Some("/work/repo"))
}
