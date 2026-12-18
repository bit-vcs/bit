///| Benchmarks for worktree status

///|
/// Run with:
/// - moon bench -p mizchi/bit/lib --target native -f bench_status_test.mbt

///|
let bench_root : String = "/bench_status"

///|
fn setup_status_repo(
  file_count : Int32,
  dirty_count : Int32,
) -> @bit.TestFs raise @bit.GitError {
  let fs = @bit.TestFs::new()
  ignore(@bit_lib.init_repo(fs, bench_root)) catch {
    _ => ()
  }
  for i in 0..<file_count {
    fs.write_string(bench_root + "/file_\{i}.txt", "content\n")
  }
  @bit_lib.add_paths(fs, fs, bench_root, ["."])
  ignore(
    @bit_lib.commit(
      fs, fs, bench_root, "msg\n", "Bench <bench@example.com>", 1700000000L,
    ),
  )
  for i in 0..<dirty_count {
    fs.write_string(bench_root + "/file_\{i}.txt", "changed\n")
  }
  fs
}

///|
let bench_status_clean_small : @bit.TestFs = try! setup_status_repo(200, 0)

///|
let bench_status_dirty_small : @bit.TestFs = try! setup_status_repo(200, 20)

///|
let bench_status_clean_large : @bit.TestFs = try! setup_status_repo(1000, 0)

///|
test "bench status clean small" (b : @bench.T) {
  b.bench(fn() {
    let mut out = 0
    @async.run_async_main(async fn() {
      let st = @bit_lib.status(bench_status_clean_small, bench_root)
      out = st.untracked.length()
    })
    b.keep(out)
  })
}

///|
test "bench status dirty small" (b : @bench.T) {
  b.bench(fn() {
    let mut out = 0
    @async.run_async_main(async fn() {
      let st = @bit_lib.status(bench_status_dirty_small, bench_root)
      out = st.unstaged_modified.length()
    })
    b.keep(out)
  })
}

///|
test "bench status clean large" (b : @bench.T) {
  b.bench(fn() {
    let mut out = 0
    @async.run_async_main(async fn() {
      let st = @bit_lib.status(bench_status_clean_large, bench_root)
      out = st.untracked.length()
    })
    b.keep(out)
  })
}

///|
// Pre-computed Status snapshots: the bench only measures the formatter so we
// hoist the (slow) async status() call to package init.
let bench_status_dirty_small_snapshot : @bit_lib.Status = {
  let mut snapshot = None
  @async.run_async_main(async fn() {
    snapshot = Some(@bit_lib.status(bench_status_dirty_small, bench_root))
  })
  snapshot.unwrap()
}

///|
test "bench status_porcelain_from dirty small" (b : @bench.T) {
  b.bench(fn() {
    let lines = @bit_lib.status_porcelain_from(
      bench_status_dirty_small_snapshot,
    )
    b.keep(lines.length())
  })
}

///|
async test "racy_git: unchanged file is not reported" {
  let fs = @bit.TestFs::new()
  ignore(@bit_lib.init_repo(fs, "/repo")) catch {
    _ => ()
  }
  fs.write_string("/repo/a.txt", "hello\n")
  @bit_lib.add_paths(fs, fs, "/repo", ["a.txt"])
  ignore(
    @bit_lib.commit(
      fs, fs, "/repo", "msg\n", "Test <t@example.com>", 1700000000L,
    ),
  )
  let st = @bit_lib.status(fs, "/repo")
  assert_true(st.unstaged_modified.length() == 0)
}
