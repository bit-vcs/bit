///| Tests for PR system

///|
/// Test adapter: TestFs -> ObjectStore
struct TestObjectStore {
  fs : @bit.TestFs
  git_dir : String
}

///|
impl @lib.ObjectStore for TestObjectStore with fn get(self, id) {
  let db = @lib.ObjectDb::load_lazy(self.fs, self.git_dir)
  db.get(self.fs, id)
}

///|
impl @lib.ObjectStore for TestObjectStore with fn put(self, obj_type, content) {
  let (id, compressed) = @bit.create_object(obj_type, content)
  let hex = id.to_hex()
  let dir = self.git_dir +
    "/objects/" +
    String::unsafe_substring(hex, start=0, end=2)
  let path = dir + "/" + String::unsafe_substring(hex, start=2, end=40)
  self.fs.mkdir_p(dir)
  self.fs.write_file(path, compressed)
  id
}

///|
impl @lib.ObjectStore for TestObjectStore with fn has(self, id) {
  let db = @lib.ObjectDb::load_lazy(self.fs, self.git_dir)
  let obj = db.get(self.fs, id)
  obj is Some(_)
}

///|
/// Test adapter: TestFs -> RefStore
struct TestRefStore {
  fs : @bit.TestFs
  git_dir : String
}

///|
impl @lib.RefStore for TestRefStore with fn resolve(self, ref_name) {
  @lib.resolve_ref(self.fs, self.git_dir, ref_name)
}

///|
impl @lib.RefStore for TestRefStore with fn update(self, ref_name, id) {
  match id {
    Some(commit_id) => {
      let ref_path = self.git_dir + "/" + ref_name
      let dir = test_parent_path(ref_path)
      self.fs.mkdir_p(dir)
      self.fs.write_string(ref_path, commit_id.to_hex() + "\n")
    }
    None => ()
  }
}

///|
impl @lib.RefStore for TestRefStore with fn list(self, _prefix) {
  ignore(self)
  []
}

///|
fn test_parent_path(path : String) -> String {
  match path.rev_find("/") {
    None => "."
    Some(0) => "."
    Some(idx) => String::unsafe_substring(path, start=0, end=idx)
  }
}

///|
/// Test adapter: Clock
struct TestClock {
  mut time : Int64
}

///|
impl @lib.Clock for TestClock with fn now(self) {
  let t = self.time
  self.time = self.time + 1L
  t
}

///|
fn make_test_stores() -> (&@lib.ObjectStore, &@lib.RefStore, &@lib.Clock) {
  let fs = @bit.TestFs::new()
  fs.mkdir_p("/repo/.git/refs/heads")
  fs.mkdir_p("/repo/.git/objects")
  let objects : TestObjectStore = { fs, git_dir: "/repo/.git", }
  let refs : TestRefStore = { fs, git_dir: "/repo/.git", }
  let clock : TestClock = { time: 1706745600L, }
  (objects, refs, clock)
}

///|
fn setup_repo_with_branch() -> (
  @bit.TestFs,
  &@lib.ObjectStore,
  &@lib.RefStore,
  &@lib.Clock,
) {
  let fs = @bit.TestFs::new()
  fs.mkdir_p("/repo/.git/refs/heads")
  fs.mkdir_p("/repo/.git/objects")
  let objects : TestObjectStore = { fs, git_dir: "/repo/.git", }
  let refs : TestRefStore = { fs, git_dir: "/repo/.git", }
  let clock : TestClock = { time: 1706745600L, }
  // Create initial commit on main
  let blob_content = "Hello, world!\n"
  let (blob_id, blob_compressed) = @bit.create_blob_string(blob_content)
  write_test_object(fs, "/repo/.git", blob_id, blob_compressed)
  let tree_entries = [@bit.TreeEntry::new("100644", "README.md", blob_id)]
  let (tree_id, tree_compressed) = @bit.create_tree(tree_entries)
  write_test_object(fs, "/repo/.git", tree_id, tree_compressed)
  let commit = @bit.Commit::new(
    tree_id,
    [],
    "Alice <alice@example.com>",
    1706745600L,
    "+0000",
    "Alice <alice@example.com>",
    1706745600L,
    "+0000",
    "Initial commit\n",
  )
  let (commit_id, commit_compressed) = @bit.create_commit(commit)
  write_test_object(fs, "/repo/.git", commit_id, commit_compressed)
  fs.write_string("/repo/.git/refs/heads/main", commit_id.to_hex() + "\n")
  fs.write_string("/repo/.git/HEAD", "ref: refs/heads/main\n")
  // Create feature branch with different content
  let feature_blob = "Hello, feature!\n"
  let (feature_blob_id, feature_blob_compressed) = @bit.create_blob_string(
    feature_blob,
  )
  write_test_object(fs, "/repo/.git", feature_blob_id, feature_blob_compressed)
  let feature_tree_entries = [
    @bit.TreeEntry::new("100644", "README.md", feature_blob_id),
  ]
  let (feature_tree_id, feature_tree_compressed) = @bit.create_tree(
    feature_tree_entries,
  )
  write_test_object(fs, "/repo/.git", feature_tree_id, feature_tree_compressed)
  let feature_commit = @bit.Commit::new(
    feature_tree_id,
    [commit_id],
    "Bob <bob@example.com>",
    1706832000L,
    "+0000",
    "Bob <bob@example.com>",
    1706832000L,
    "+0000",
    "Add feature\n",
  )
  let (feature_commit_id, feature_commit_compressed) = @bit.create_commit(
    feature_commit,
  )
  write_test_object(
    fs, "/repo/.git", feature_commit_id, feature_commit_compressed,
  )
  fs.write_string(
    "/repo/.git/refs/heads/feature",
    feature_commit_id.to_hex() + "\n",
  )
  (fs, objects, refs, clock)
}

///|
fn write_test_object(
  fs : @bit.TestFs,
  git_dir : String,
  id : @bit.ObjectId,
  compressed : Bytes,
) -> Unit {
  let hex = id.to_hex()
  let dir = git_dir + "/objects/" + short_hex_test(hex, 0, 2)
  let path = dir + "/" + short_hex_test(hex, 2, 40)
  fs.mkdir_p(dir)
  fs.write_file(path, compressed)
}

///|
fn short_hex_test(hex : String, start : Int32, end : Int32) -> String {
  String::unsafe_substring(hex, start~, end~)
}

///|
test "pr: init creates notes ref on first write" {
  let (fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  assert_false(fs.is_file("/repo/.git/refs/notes/bit-hub"))
  let _ = hub.create_pr(
    objects, refs, clock, "Init PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  assert_true(fs.is_file("/repo/.git/refs/notes/bit-hub"))
}

///|
test "work item: meta key uses canonical namespace" {
  @test.assert_eq(@bitx_hub.work_item_meta_key("abc"), "hub/work-item/abc/meta")
}

///|
test "pr: create and get PR" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let pr = prs.create_pr(
    objects, refs, clock, "Fix authentication bug", "This PR fixes the auth issue.\n\nDetails here.",
    "refs/heads/feature", "refs/heads/main", "alice@example.com",
  )
  let pr_id = pr.id()
  assert_true(pr_id.length() > 0)
  @test.assert_eq(pr.title(), "Fix authentication bug")
  @test.assert_eq(pr.state(), @bitx_hub.PrState::Open)
  // Retrieve PR
  let retrieved = prs.get_pr(objects, pr_id)
  assert_true(retrieved is Some(_))
  guard retrieved is Some(r) else { panic() }
  @test.assert_eq(r.title(), "Fix authentication bug")
  @test.assert_eq(r.source_branch(), "refs/heads/feature")
  @test.assert_eq(r.target_branch(), "refs/heads/main")
  let record = prs.store.get_record(
    objects,
    @bitx_hub.work_item_meta_key(pr_id),
  )
  guard record is Some(stored) else { panic() }
  @test.assert_eq(stored.kind, "work-item")
  assert_true(stored.payload.has_prefix("work-item "))
}

///|
test "pr: get/list supports canonical work-item record" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let source = refs.resolve("refs/heads/feature")
  guard source is Some(source_commit) else { panic() }
  let target = refs.resolve("refs/heads/main")
  guard target is Some(target_commit) else { panic() }
  let imported = @bitx_hub.PullRequest::new(
    "work-item-pr",
    "WorkItem PR",
    "stored as work-item kind",
    "refs/heads/feature",
    source_commit,
    "refs/heads/main",
    target_commit,
    "alice@example.com",
    100L,
    100L,
    @bitx_hub.PrState::Open,
    [],
  )
  ignore(
    hub.store.put_record(
      objects,
      refs,
      clock,
      @bitx_hub.work_item_meta_key(imported.id()),
      @bitx_hub.canonical_work_item_record_kind(),
      imported.to_work_item().serialize(),
      imported.author(),
    ),
  )
  let found = hub.get_pr(objects, imported.id())
  assert_true(found is Some(_))
  let prs = hub.list_prs(objects)
  @test.assert_eq(prs.length(), 1)
  @test.assert_eq(prs[0].id(), imported.id())
}

///|
test "pr: list ignores legacy namespace records" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let source = refs.resolve("refs/heads/feature")
  guard source is Some(source_commit) else { panic() }
  let target = refs.resolve("refs/heads/main")
  guard target is Some(target_commit) else { panic() }
  let legacy_pr = @bitx_hub.PullRequest::new(
    "legacy-pr",
    "Legacy namespace PR",
    "out of canonical namespace",
    "refs/heads/feature",
    source_commit,
    "refs/heads/main",
    target_commit,
    "alice@example.com",
    100L,
    100L,
    @bitx_hub.PrState::Open,
    [],
  )
  ignore(
    hub.store.put_record(
      objects,
      refs,
      clock,
      "hub/pr/\{legacy_pr.id()}/meta",
      @bitx_hub.canonical_work_item_record_kind(),
      legacy_pr.to_work_item().serialize(),
      legacy_pr.author(),
    ),
  )
  let found = hub.get_pr(objects, legacy_pr.id())
  assert_true(found is None)
  let prs = hub.list_prs(objects)
  @test.assert_eq(prs.length(), 0)
}

///|
test "pr: list PRs" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let _ = prs.create_pr(
    objects, refs, clock, "PR 1", "First PR", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let _ = prs.create_pr(
    objects, refs, clock, "PR 2", "Second PR", "refs/heads/feature", "refs/heads/main",
    "bob@example.com",
  )
  let all = prs.list_prs(objects)
  @test.assert_eq(all.length(), 2)
  let open_hub = prs.list_prs(objects, state=Some(@bitx_hub.PrState::Open))
  @test.assert_eq(open_hub.length(), 2)
}

///|
test "pr proposal: propose and list without mutating canonical PR list" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let proposed = hub.propose_pr(
    objects, refs, clock, "Proposal PR", "From external peer", "refs/heads/feature",
    "refs/heads/main", "carol@example.com",
  )
  let proposals = hub.list_pr_proposals(objects)
  @test.assert_eq(proposals.length(), 1)
  @test.assert_eq(proposals[0].id(), proposed.id())
  @test.assert_eq(proposals[0].title(), "Proposal PR")
  let canonical = hub.list_prs(objects)
  @test.assert_eq(canonical.length(), 0)
}

///|
test "pr proposal: classify as notify-only trigger" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let proposed = hub.propose_pr(
    objects, refs, clock, "Notify proposal", "Only notify should fire", "refs/heads/feature",
    "refs/heads/main", "dave@example.com",
  )
  let proposal_key = @bitx_hub.pr_proposal_meta_key(proposed.id())
  let proposal_record = hub.store.get_record(objects, proposal_key)
  guard proposal_record is Some(record) else { panic() }
  @test.assert_eq(
    @bitx_hub.classify_record_trigger(record),
    @bitx_hub.RecordTriggerClass::NotifyOnly,
  )
  @test.assert_eq(
    @bitx_hub.record_notify_topic(record),
    Some("hub.pr.proposal"),
  )
}

///|
test "pr: classify canonical records as full triggers" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Canonical PR", "Should keep full triggers", "refs/heads/feature",
    "refs/heads/main", "erin@example.com",
  )
  let key = @bitx_hub.work_item_meta_key(pr.id())
  let record = hub.store.get_record(objects, key)
  guard record is Some(r) else { panic() }
  @test.assert_eq(
    @bitx_hub.classify_record_trigger(r),
    @bitx_hub.RecordTriggerClass::Full,
  )
  @test.assert_eq(@bitx_hub.record_notify_topic(r), None)
}

///|
test "pr: close PR" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let pr = prs.create_pr(
    objects, refs, clock, "Test PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let pr_id = pr.id()
  prs.close_pr(objects, refs, clock, pr_id)
  let closed = prs.get_pr(objects, pr_id)
  guard closed is Some(pr) else { panic() }
  @test.assert_eq(pr.state(), @bitx_hub.PrState::Closed)
}

///|
test "pr: reopen PR" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let pr = prs.create_pr(
    objects, refs, clock, "Test PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let pr_id = pr.id()
  prs.close_pr(objects, refs, clock, pr_id)
  prs.reopen_pr(objects, refs, clock, pr_id)
  let reopened = prs.get_pr(objects, pr_id)
  guard reopened is Some(pr2) else { panic() }
  @test.assert_eq(pr2.state(), @bitx_hub.PrState::Open)
}

///|
test "pr: reopen open PR fails" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let pr = prs.create_pr(
    objects, refs, clock, "Test PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  ignore(
    prs.reopen_pr(objects, refs, clock, pr.id()) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("not closed"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "pr: update PR" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Original Title", "Original body", "refs/heads/feature",
    "refs/heads/main", "alice@example.com",
  )
  let pr_id = pr.id()
  // Update title and body
  let updated = hub.update_pr(
    objects,
    refs,
    clock,
    pr_id,
    title=Some("Updated Title"),
    body=Some("Updated body with more details"),
  )
  @test.assert_eq(updated.title(), "Updated Title")
  @test.assert_eq(updated.body(), "Updated body with more details")
  // Verify persisted
  let retrieved = hub.get_pr(objects, pr_id)
  guard retrieved is Some(pr) else { panic() }
  @test.assert_eq(pr.title(), "Updated Title")
}

///|
test "pr: update PR labels" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Test PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let pr_id = pr.id()
  // Add labels
  let updated = hub.update_pr(
    objects,
    refs,
    clock,
    pr_id,
    labels=Some(["bug", "urgent"]),
  )
  @test.assert_eq(updated.labels().length(), 2)
  assert_true(updated.labels().contains("bug"))
}

///|
test "pr: add and list comments" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let pr = prs.create_pr(
    objects, refs, clock, "Test PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let pr_id = pr.id()
  let c1 = prs.add_comment(
    objects, refs, clock, pr_id, "bob@example.com", "LGTM!",
  )
  let c2 = prs.add_comment(
    objects,
    refs,
    clock,
    pr_id,
    "carol@example.com",
    "One minor issue",
    file_path=Some("src/main.mbt"),
    line_number=Some(42),
  )
  assert_true(c1.id().length() > 0)
  assert_true(c2.file_path() is Some(_))
  let comments = prs.list_comments(objects, pr_id)
  @test.assert_eq(comments.length(), 2)
  @test.assert_eq(comments[0].body(), "LGTM!")
}

///|
test "pr: submit and list reviews" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let pr = prs.create_pr(
    objects, refs, clock, "Test PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let pr_id = pr.id()
  let feature_id = refs.resolve("refs/heads/feature")
  guard feature_id is Some(fid) else { panic() }
  let r1 = prs.submit_review(
    objects,
    refs,
    clock,
    pr_id,
    "bob@example.com",
    @bitx_hub.ReviewVerdict::Approved,
    "Looks good!",
    fid,
  )
  @test.assert_eq(r1.verdict(), @bitx_hub.ReviewVerdict::Approved)
  let reviews = prs.list_reviews(objects, pr_id)
  @test.assert_eq(reviews.length(), 1)
  assert_true(prs.is_approved(objects, pr_id))
}

///|
test "pr: is_approved with request changes" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let pr = prs.create_pr(
    objects, refs, clock, "Test PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let pr_id = pr.id()
  let feature_id = refs.resolve("refs/heads/feature")
  guard feature_id is Some(fid) else { panic() }
  // First approval
  let _ = prs.submit_review(
    objects,
    refs,
    clock,
    pr_id,
    "bob@example.com",
    @bitx_hub.ReviewVerdict::Approved,
    "LGTM",
    fid,
  )
  assert_true(prs.is_approved(objects, pr_id))
  // Request changes
  let _ = prs.submit_review(
    objects,
    refs,
    clock,
    pr_id,
    "carol@example.com",
    @bitx_hub.ReviewVerdict::RequestChanges,
    "Please fix X",
    fid,
  )
  assert_false(prs.is_approved(objects, pr_id))
}

///|
test "pr merge policy: required approvals blocks until approved" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Policy PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let policy = @bitx_hub.PrMergePolicy::new(1, true, false)
  ignore(
    hub.check_merge_policy(objects, refs, pr.id(), policy) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("required approvals=1"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "pr merge policy: request changes blocks when disabled" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Policy PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let feature_id = refs.resolve("refs/heads/feature")
  guard feature_id is Some(fid) else { panic() }
  let _ = hub.submit_review(
    objects,
    refs,
    clock,
    pr.id(),
    "bob@example.com",
    @bitx_hub.ReviewVerdict::RequestChanges,
    "needs work",
    fid,
  )
  let policy = @bitx_hub.PrMergePolicy::new(0, false, false)
  ignore(
    hub.check_merge_policy(objects, refs, pr.id(), policy) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("request-changes review is present"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "pr merge policy: require signed records fails without signing key" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Policy PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let policy = @bitx_hub.PrMergePolicy::new(0, true, true)
  ignore(
    hub.check_merge_policy(objects, refs, pr.id(), policy) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("signing key"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "pr merge policy: require signed records rejects unsigned PR with key" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Unsigned PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let policy = @bitx_hub.PrMergePolicy::new(0, true, true)
  ignore(
    hub.check_merge_policy(
      objects,
      refs,
      pr.id(),
      policy,
      signing_key=Some("k1"),
    ) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("PR metadata is unsigned"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "pr workflow: record and list latest workflow result" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Workflow PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let _ = hub.record_pr_workflow(
    objects,
    refs,
    clock,
    pr.id(),
    "test",
    @bitx_hub.PrWorkflowStatus::Failed,
    "fp-1",
    "ci@example.com",
    txn_id=Some("txn-failed"),
    summary="failed",
  )
  let _ = hub.record_pr_workflow(
    objects,
    refs,
    clock,
    pr.id(),
    "test",
    @bitx_hub.PrWorkflowStatus::Success,
    "fp-2",
    "ci@example.com",
    txn_id=Some("txn-success"),
    summary="passed",
  )
  let workflows = hub.list_pr_workflows(objects, pr.id())
  @test.assert_eq(workflows.length(), 1)
  @test.assert_eq(workflows[0].task(), "test")
  @test.assert_eq(workflows[0].status(), @bitx_hub.PrWorkflowStatus::Success)
  @test.assert_eq(workflows[0].workspace_fingerprint(), "fp-2")
}

///|
test "pr merge policy: required workflows block until latest status is success" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Workflow Gate PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let policy = @bitx_hub.PrMergePolicy::new(0, true, false, required_workflows=[
    "test",
  ])
  ignore(
    hub.check_merge_policy(objects, refs, pr.id(), policy) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("required workflow 'test'"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "pr merge policy: required workflows accepts latest success status" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Workflow Gate PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let _ = hub.record_pr_workflow(
    objects,
    refs,
    clock,
    pr.id(),
    "test",
    @bitx_hub.PrWorkflowStatus::Failed,
    "fp-failed",
    "ci@example.com",
    txn_id=Some("txn-failed"),
  )
  let _ = hub.record_pr_workflow(
    objects,
    refs,
    clock,
    pr.id(),
    "test",
    @bitx_hub.PrWorkflowStatus::Success,
    "fp-success",
    "ci@example.com",
    txn_id=Some("txn-success"),
  )
  let policy = @bitx_hub.PrMergePolicy::new(0, true, false, required_workflows=[
    "test",
  ])
  hub.check_merge_policy(objects, refs, pr.id(), policy)
}

///|
test "pr: merge fast-forward" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let pr = prs.create_pr(
    objects, refs, clock, "Test PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let pr_id = pr.id()
  assert_true(prs.can_merge(objects, refs, pr_id))
  let result = prs.merge_pr(
    objects,
    refs,
    clock,
    pr_id,
    "alice@example.com",
    strategy=@bitx_hub.PrMergeStrategy::FastForward,
  )
  assert_true(result.success())
  assert_true(result.commit_id() is Some(_))
  @test.assert_eq(result.message(), "Fast-forward merge completed")
  // Verify PR is marked as merged
  let merged = prs.get_pr(objects, pr_id)
  guard merged is Some(pr) else { panic() }
  @test.assert_eq(pr.state(), @bitx_hub.PrState::Merged)
}

///|
test "pr: merge squash" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Test PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let pr_id = pr.id()
  let result = hub.merge_pr(
    objects,
    refs,
    clock,
    pr_id,
    "alice@example.com",
    strategy=@bitx_hub.PrMergeStrategy::Squash,
  )
  assert_true(result.success())
  @test.assert_eq(result.message(), "Squash merge completed")
  let merged = hub.get_pr(objects, pr_id)
  guard merged is Some(pr) else { panic() }
  @test.assert_eq(pr.state(), @bitx_hub.PrState::Merged)
}

///|
test "pr: merge commit" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let pr = hub.create_pr(
    objects, refs, clock, "Test PR", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let pr_id = pr.id()
  let result = hub.merge_pr(
    objects,
    refs,
    clock,
    pr_id,
    "alice@example.com",
    strategy=@bitx_hub.PrMergeStrategy::Merge,
  )
  assert_true(result.success())
  @test.assert_eq(result.message(), "Merge commit created")
  let merged = hub.get_pr(objects, pr_id)
  guard merged is Some(pr) else { panic() }
  @test.assert_eq(pr.state(), @bitx_hub.PrState::Merged)
}

///|
test "format: serialize and parse PullRequest" {
  let pr = @bitx_hub.PullRequest::new(
    "42",
    "Test PR",
    "Description\nwith multiple lines",
    "refs/heads/feature",
    @bit.ObjectId::zero(),
    "refs/heads/main",
    @bit.ObjectId::zero(),
    "alice@example.com",
    1706745600L,
    1706832000L,
    @bitx_hub.PrState::Open,
    ["bug", "urgent"],
  )
  let serialized = pr.serialize()
  let parsed = @bitx_hub.parse_legacy_pull_request(serialized)
  @test.assert_eq(parsed.id(), "42")
  @test.assert_eq(parsed.title(), "Test PR")
  @test.assert_eq(parsed.labels().length(), 2)
  assert_true(parsed.labels().contains("bug"))
}

///|
test "format: serialize and parse PullRequest with source metadata" {
  let pr = @bitx_hub.PullRequest::new(
    "44",
    "Fork PR",
    "Body",
    "feature",
    @bit.ObjectId::zero(),
    "main",
    @bit.ObjectId::zero(),
    "alice@example.com",
    1706745600L,
    1706832000L,
    @bitx_hub.PrState::Open,
    [],
    source_repo=Some("contrib/bit"),
    source_ref=Some("refs/heads/feature"),
  )
  let serialized = pr.serialize()
  let parsed = @bitx_hub.parse_legacy_pull_request(serialized)
  guard parsed.source_repo() is Some(repo) else { panic() }
  @test.assert_eq(repo, "contrib/bit")
  guard parsed.source_ref() is Some(source_ref) else { panic() }
  @test.assert_eq(source_ref, "refs/heads/feature")
}

///|
test "format: serialize and parse PrComment" {
  let comment = @bitx_hub.PrComment::new(
    "abc123",
    "1",
    "bob@example.com",
    "Great work!",
    1706832000L,
    file_path=Some("src/lib.mbt"),
    line_number=Some(42),
  )
  let serialized = comment.serialize()
  let parsed = @bitx_hub.parse_pr_comment(serialized)
  @test.assert_eq(parsed.id(), "abc123")
  @test.assert_eq(parsed.pr_id(), "1")
  assert_true(parsed.file_path() is Some(_))
  guard parsed.file_path() is Some(fp) else { panic() }
  @test.assert_eq(fp, "src/lib.mbt")
}

///|
test "format: serialize and parse PrReview" {
  let review = @bitx_hub.PrReview::new(
    "rev123",
    "1",
    "carol@example.com",
    @bitx_hub.ReviewVerdict::Approved,
    "LGTM!",
    1706918400L,
    @bit.ObjectId::zero(),
  )
  let serialized = review.serialize()
  let parsed = @bitx_hub.parse_pr_review(serialized)
  @test.assert_eq(parsed.id(), "rev123")
  @test.assert_eq(parsed.verdict(), @bitx_hub.ReviewVerdict::Approved)
}

///|
test "issue: create and get issue" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let issue = prs.create_issue(
    objects,
    refs,
    clock,
    "Bug report",
    "Description of the bug",
    "alice@example.com",
    labels=["bug"],
  )
  let issue_id = issue.id()
  assert_true(issue_id.length() > 0)
  @test.assert_eq(issue.title(), "Bug report")
  @test.assert_eq(issue.state(), @bitx_hub.IssueState::Open)
  let retrieved = prs.get_issue(objects, issue_id)
  assert_true(retrieved is Some(_))
  guard retrieved is Some(i) else { panic() }
  @test.assert_eq(i.title(), "Bug report")
  @test.assert_eq(i.labels().length(), 1)
  let record = prs.store.get_record(
    objects,
    @bitx_hub.work_item_meta_key(issue_id),
  )
  guard record is Some(stored) else { panic() }
  @test.assert_eq(stored.kind, "work-item")
  assert_true(stored.payload.has_prefix("work-item "))
}

///|
test "issue: get/list supports canonical work-item record" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let imported = @bitx_hub.Issue::new(
    "work-item-issue",
    "WorkItem issue",
    "stored as work-item kind",
    "alice@example.com",
    100L,
    100L,
    @bitx_hub.IssueState::Open,
  )
  ignore(
    hub.store.put_record(
      objects,
      refs,
      clock,
      @bitx_hub.work_item_meta_key(imported.id()),
      @bitx_hub.canonical_work_item_record_kind(),
      imported.to_work_item().serialize(),
      imported.author(),
    ),
  )
  let found = hub.get_issue(objects, imported.id())
  assert_true(found is Some(_))
  let issues = hub.list_issues(objects)
  @test.assert_eq(issues.length(), 1)
  @test.assert_eq(issues[0].id(), imported.id())
}

///|
test "issue: list ignores legacy namespace records" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let legacy_issue = @bitx_hub.Issue::new(
    "legacy-issue",
    "Legacy namespace issue",
    "out of canonical namespace",
    "alice@example.com",
    100L,
    100L,
    @bitx_hub.IssueState::Open,
  )
  ignore(
    hub.store.put_record(
      objects,
      refs,
      clock,
      "hub/issue/\{legacy_issue.id()}/meta",
      @bitx_hub.canonical_work_item_record_kind(),
      legacy_issue.to_work_item().serialize(),
      legacy_issue.author(),
    ),
  )
  let found = hub.get_issue(objects, legacy_issue.id())
  assert_true(found is None)
  let issues = hub.list_issues(objects)
  @test.assert_eq(issues.length(), 0)
}

///|
test "issue: list issues" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let _ = prs.create_issue(
    objects, refs, clock, "Issue 1", "First", "alice@example.com",
  )
  let _ = prs.create_issue(
    objects, refs, clock, "Issue 2", "Second", "bob@example.com",
  )
  let all = prs.list_issues(objects)
  @test.assert_eq(all.length(), 2)
  let open_issues = prs.list_issues(
    objects,
    state=Some(@bitx_hub.IssueState::Open),
  )
  @test.assert_eq(open_issues.length(), 2)
}

///|
test "issue: close issue" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let issue = prs.create_issue(
    objects, refs, clock, "Test Issue", "Body", "alice@example.com",
  )
  let issue_id = issue.id()
  prs.close_issue(objects, refs, clock, issue_id)
  let closed = prs.get_issue(objects, issue_id)
  guard closed is Some(issue) else { panic() }
  @test.assert_eq(issue.state(), @bitx_hub.IssueState::Closed)
}

///|
test "issue: reopen issue" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let issue = prs.create_issue(
    objects, refs, clock, "Test Issue", "Body", "alice@example.com",
  )
  let issue_id = issue.id()
  prs.close_issue(objects, refs, clock, issue_id)
  prs.reopen_issue(objects, refs, clock, issue_id)
  let reopened = prs.get_issue(objects, issue_id)
  guard reopened is Some(issue2) else { panic() }
  @test.assert_eq(issue2.state(), @bitx_hub.IssueState::Open)
}

///|
test "issue: reopen open issue fails" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let issue = prs.create_issue(
    objects, refs, clock, "Test Issue", "Body", "alice@example.com",
  )
  ignore(
    prs.reopen_issue(objects, refs, clock, issue.id()) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("not closed"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "issue: add and list comments" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let issue = prs.create_issue(
    objects, refs, clock, "Test Issue", "Body", "alice@example.com",
  )
  let issue_id = issue.id()
  let c1 = prs.add_issue_comment(
    objects, refs, clock, issue_id, "bob@example.com", "Thanks for reporting!",
  )
  let c2 = prs.add_issue_comment(
    objects, refs, clock, issue_id, "carol@example.com", "I can reproduce this",
  )
  assert_true(c1.id().length() > 0)
  assert_true(c2.id().length() > 0)
  let comments = prs.list_issue_comments(objects, issue_id)
  @test.assert_eq(comments.length(), 2)
}

///|
test "issue: link PR to issue" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let prs = @bitx_hub.Hub::init(objects, refs)
  let issue = prs.create_issue(
    objects, refs, clock, "Bug", "Fix needed", "alice@example.com",
  )
  let pr = prs.create_pr(
    objects, refs, clock, "Fix bug", "Fixes #1", "refs/heads/feature", "refs/heads/main",
    "bob@example.com",
  )
  let issue_id = issue.id()
  let pr_id = pr.id()
  prs.link_pr_to_issue(objects, refs, clock, issue_id, pr_id)
  let updated = prs.get_issue(objects, issue_id)
  guard updated is Some(i) else { panic() }
  @test.assert_eq(i.linked_prs().length(), 1)
  assert_true(i.linked_prs().contains(pr_id))
}

///|
test "issue: link cross-repo issue" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let issue = hub.create_issue(
    objects,
    refs,
    clock,
    "Test issue",
    "body",
    "alice",
    labels=[],
    assignees=[],
  )
  hub.link_issue(objects, refs, clock, issue.id(), "bit-vcs/other#deadbeef")
  let updated = hub.get_issue(objects, issue.id())
  assert_true(updated is Some(_))
  let updated = updated.unwrap()
  @test.assert_eq(updated.linked_issues(), ["bit-vcs/other#deadbeef"])
}

///|
test "issue: update issue" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let issue = hub.create_issue(
    objects, refs, clock, "Original Title", "Original body", "alice@example.com",
  )
  let issue_id = issue.id()
  let updated = hub.update_issue(
    objects,
    refs,
    clock,
    issue_id,
    title=Some("Updated Title"),
    body=Some("Updated body"),
  )
  @test.assert_eq(updated.title(), "Updated Title")
  @test.assert_eq(updated.body(), "Updated body")
  let retrieved = hub.get_issue(objects, issue_id)
  guard retrieved is Some(issue) else { panic() }
  @test.assert_eq(issue.title(), "Updated Title")
}

///|
test "issue: update issue labels and assignees" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let issue = hub.create_issue(
    objects, refs, clock, "Bug", "Details", "alice@example.com",
  )
  let issue_id = issue.id()
  let updated = hub.update_issue(
    objects,
    refs,
    clock,
    issue_id,
    labels=Some(["bug", "critical"]),
    assignees=Some(["bob@example.com"]),
  )
  @test.assert_eq(updated.labels().length(), 2)
  @test.assert_eq(updated.assignees().length(), 1)
  assert_true(updated.assignees().contains("bob@example.com"))
}

///|
test "issue: add_dep sets blocked_by and blocking on both issues" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let a = hub.create_issue(
    objects, refs, clock, "A", "Body", "alice@example.com",
  )
  let b = hub.create_issue(
    objects, refs, clock, "B", "Body", "alice@example.com",
  )
  hub.add_dep(objects, refs, clock, a.id(), b.id())
  let updated_a = hub.get_issue(objects, a.id())
  guard updated_a is Some(ua) else { panic() }
  @test.assert_eq(ua.blocked_by(), [b.id()])
  let updated_b = hub.get_issue(objects, b.id())
  guard updated_b is Some(ub) else { panic() }
  @test.assert_eq(ub.blocking(), [a.id()])
}

///|
test "issue: add_dep is idempotent when called twice" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let a = hub.create_issue(
    objects, refs, clock, "A", "Body", "alice@example.com",
  )
  let b = hub.create_issue(
    objects, refs, clock, "B", "Body", "alice@example.com",
  )
  hub.add_dep(objects, refs, clock, a.id(), b.id())
  hub.add_dep(objects, refs, clock, a.id(), b.id())
  let updated_a = hub.get_issue(objects, a.id())
  guard updated_a is Some(ua) else { panic() }
  @test.assert_eq(ua.blocked_by().length(), 1)
}

///|
test "issue: remove_dep clears blocked_by and blocking on both issues" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let a = hub.create_issue(
    objects, refs, clock, "A", "Body", "alice@example.com",
  )
  let b = hub.create_issue(
    objects, refs, clock, "B", "Body", "alice@example.com",
  )
  hub.add_dep(objects, refs, clock, a.id(), b.id())
  hub.remove_dep(objects, refs, clock, a.id(), b.id())
  let updated_a = hub.get_issue(objects, a.id())
  guard updated_a is Some(ua) else { panic() }
  @test.assert_eq(ua.blocked_by(), [])
  let updated_b = hub.get_issue(objects, b.id())
  guard updated_b is Some(ub) else { panic() }
  @test.assert_eq(ub.blocking(), [])
}

///|
test "issue: add_dep rejects an issue depending on itself" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let a = hub.create_issue(
    objects, refs, clock, "A", "Body", "alice@example.com",
  )
  ignore(
    hub.add_dep(objects, refs, clock, a.id(), a.id()) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("depend on itself"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "issue: add_dep rejects a direct cycle" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let a = hub.create_issue(
    objects, refs, clock, "A", "Body", "alice@example.com",
  )
  let b = hub.create_issue(
    objects, refs, clock, "B", "Body", "alice@example.com",
  )
  hub.add_dep(objects, refs, clock, a.id(), b.id())
  ignore(
    hub.add_dep(objects, refs, clock, b.id(), a.id()) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("cycle"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "issue: add_dep rejects a transitive cycle" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let a = hub.create_issue(
    objects, refs, clock, "A", "Body", "alice@example.com",
  )
  let b = hub.create_issue(
    objects, refs, clock, "B", "Body", "alice@example.com",
  )
  let c = hub.create_issue(
    objects, refs, clock, "C", "Body", "alice@example.com",
  )
  // a is blocked by b, b is blocked by c: a -> b -> c
  hub.add_dep(objects, refs, clock, a.id(), b.id())
  hub.add_dep(objects, refs, clock, b.id(), c.id())
  // c depending on a would close the loop: a -> b -> c -> a
  ignore(
    hub.add_dep(objects, refs, clock, c.id(), a.id()) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("cycle"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "work item: get returns unified issue/pr view" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let issue = hub.create_issue(
    objects,
    refs,
    clock,
    "Bug",
    "Needs fix",
    "alice@example.com",
    labels=["bug"],
    assignees=["bob@example.com"],
  )
  let pr = hub.create_pr(
    objects, refs, clock, "Fix bug", "Patch", "refs/heads/feature", "refs/heads/main",
    "carol@example.com",
  )
  let issue_item = hub.get_work_item(objects, issue.id())
  guard issue_item is Some(found_issue_item) else { panic() }
  @test.assert_eq(found_issue_item.kind(), @bitx_hub.WorkItemKind::Issue)
  @test.assert_eq(found_issue_item.state(), @bitx_hub.WorkItemState::Open)
  @test.assert_eq(found_issue_item.assignees().length(), 1)
  assert_true(found_issue_item.patch() is None)

  let pr_item = hub.get_work_item(objects, pr.id())
  guard pr_item is Some(found_pr_item) else { panic() }
  @test.assert_eq(found_pr_item.kind(), @bitx_hub.WorkItemKind::PullRequest)
  @test.assert_eq(found_pr_item.state(), @bitx_hub.WorkItemState::Open)
  @test.assert_eq(found_pr_item.assignees().length(), 0)
  guard found_pr_item.patch() is Some(pr_patch) else { panic() }
  @test.assert_eq(pr_patch.source_branch(), "refs/heads/feature")
  @test.assert_eq(pr_patch.target_branch(), "refs/heads/main")
}

///|
test "work item: list supports kind/state filters" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let issue = hub.create_issue(
    objects, refs, clock, "Issue 1", "Body", "alice@example.com",
  )
  let pr = hub.create_pr(
    objects, refs, clock, "PR 1", "Body", "refs/heads/feature", "refs/heads/main",
    "bob@example.com",
  )
  hub.close_issue(objects, refs, clock, issue.id())
  hub.close_pr(objects, refs, clock, pr.id())

  let all = hub.list_work_items(objects)
  @test.assert_eq(all.length(), 2)

  let closed = hub.list_work_items(
    objects,
    state=Some(@bitx_hub.WorkItemState::Closed),
  )
  @test.assert_eq(closed.length(), 2)

  let issue_only = hub.list_work_items(
    objects,
    state=Some(@bitx_hub.WorkItemState::Closed),
    kind=Some(@bitx_hub.WorkItemKind::Issue),
  )
  @test.assert_eq(issue_only.length(), 1)
  @test.assert_eq(issue_only[0].kind(), @bitx_hub.WorkItemKind::Issue)

  let pr_only = hub.list_work_items(
    objects,
    state=Some(@bitx_hub.WorkItemState::Closed),
    kind=Some(@bitx_hub.WorkItemKind::PullRequest),
  )
  @test.assert_eq(pr_only.length(), 1)
  @test.assert_eq(pr_only[0].kind(), @bitx_hub.WorkItemKind::PullRequest)

  let merged = hub.list_work_items(
    objects,
    state=Some(@bitx_hub.WorkItemState::Merged),
  )
  @test.assert_eq(merged.length(), 0)
}

///|
test "work item: kind is derived from patch capability" {
  let issue_like = @bitx_hub.WorkItem::new(
    "w-issue",
    "Issue title",
    "Issue body",
    "alice@example.com",
    1L,
    2L,
    @bitx_hub.WorkItemState::Open,
  )
  @test.assert_eq(issue_like.kind(), @bitx_hub.WorkItemKind::Issue)

  let patch = @bitx_hub.WorkItemPatch::new(
    "refs/heads/feature",
    @bit.ObjectId::zero(),
    "refs/heads/main",
    @bit.ObjectId::zero(),
  )
  let pr_like = @bitx_hub.WorkItem::new(
    "w-pr",
    "PR title",
    "PR body",
    "bob@example.com",
    3L,
    4L,
    @bitx_hub.WorkItemState::Open,
    patch=Some(patch),
  )
  @test.assert_eq(pr_like.kind(), @bitx_hub.WorkItemKind::PullRequest)
}

///|
test "format: serialize and parse WorkItem issue" {
  let item = @bitx_hub.WorkItem::new(
    "w-issue-1",
    "Issue title",
    "Issue body",
    "alice@example.com",
    1706745600L,
    1706832000L,
    @bitx_hub.WorkItemState::Open,
    labels=["bug"],
    assignees=["bob@example.com"],
    linked_prs=["pr-1"],
  )
  let serialized = item.serialize()
  let parsed = @bitx_hub.parse_work_item(serialized)
  @test.assert_eq(parsed.id(), "w-issue-1")
  @test.assert_eq(parsed.kind(), @bitx_hub.WorkItemKind::Issue)
  guard parsed.to_issue() is Some(issue) else { panic() }
  @test.assert_eq(issue.title(), "Issue title")
  @test.assert_eq(issue.assignees().length(), 1)
}

///|
test "format: serialize and parse WorkItem pull request" {
  let merge_id = @bit.ObjectId::from_hex(
    "abcdef0123456789abcdef0123456789abcdef01",
  ) catch {
    _ => panic()
  }
  let patch = @bitx_hub.WorkItemPatch::new(
    "refs/heads/feature",
    @bit.ObjectId::zero(),
    "refs/heads/main",
    @bit.ObjectId::zero(),
    closes_issues=["issue-1"],
    merge_commit=Some(merge_id),
    source_repo=Some("contrib/bit"),
    source_ref=Some("refs/heads/feature"),
  )
  let item = @bitx_hub.WorkItem::new(
    "w-pr-1",
    "PR title",
    "PR body",
    "carol@example.com",
    1706745600L,
    1706832000L,
    @bitx_hub.WorkItemState::Merged,
    labels=["enhancement"],
    patch=Some(patch),
  )
  let serialized = item.serialize()
  let parsed = @bitx_hub.parse_work_item(serialized)
  @test.assert_eq(parsed.id(), "w-pr-1")
  @test.assert_eq(parsed.kind(), @bitx_hub.WorkItemKind::PullRequest)
  guard parsed.to_pull_request() is Some(pr) else { panic() }
  @test.assert_eq(pr.state(), @bitx_hub.PrState::Merged)
  @test.assert_eq(pr.closes_issues().length(), 1)
  guard pr.merge_commit() is Some(parsed_merge_id) else { panic() }
  @test.assert_eq(parsed_merge_id, merge_id)
}

///|
test "format: serialize and parse Issue" {
  let issue = @bitx_hub.Issue::new(
    "42",
    "Bug report",
    "Description\nwith details",
    "alice@example.com",
    1706745600L,
    1706832000L,
    @bitx_hub.IssueState::Open,
    labels=["bug", "urgent"],
    assignees=["bob@example.com"],
  )
  let serialized = issue.serialize()
  let parsed = @bitx_hub.parse_legacy_issue(serialized)
  @test.assert_eq(parsed.id(), "42")
  @test.assert_eq(parsed.title(), "Bug report")
  @test.assert_eq(parsed.labels().length(), 2)
  @test.assert_eq(parsed.assignees().length(), 1)
}

///|
test "format: serialize and parse IssueComment" {
  let comment = @bitx_hub.IssueComment::new(
    "abc123", "1", "bob@example.com", "Thanks!", 1706832000L,
  )
  let serialized = comment.serialize()
  let parsed = @bitx_hub.parse_issue_comment(serialized)
  @test.assert_eq(parsed.id(), "abc123")
  @test.assert_eq(parsed.issue_id(), "1")
}

///|
test "notes: add and get note" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let commit_id = refs.resolve("refs/heads/main")
  guard commit_id is Some(cid) else { panic() }
  let note = hub.add_note(
    objects, refs, clock, cid, "This commit introduces the initial README.", "alice@example.com",
    1706745600L,
  )
  @test.assert_eq(note.body(), "This commit introduces the initial README.")
  @test.assert_eq(note.author(), "alice@example.com")
  let retrieved = hub.get_note(objects, refs, cid)
  assert_true(retrieved is Some(_))
  guard retrieved is Some(n) else { panic() }
  @test.assert_eq(n.body(), "This commit introduces the initial README.")
}

///|
test "notes: list notes" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let main_commit = refs.resolve("refs/heads/main")
  guard main_commit is Some(main_id) else { panic() }
  let feature_commit = refs.resolve("refs/heads/feature")
  guard feature_commit is Some(feature_id) else { panic() }
  let _ = hub.add_note(
    objects, refs, clock, main_id, "Note on main", "alice@example.com", 1706745600L,
  )
  let _ = hub.add_note(
    objects, refs, clock, feature_id, "Note on feature", "bob@example.com", 1706832000L,
  )
  let notes = hub.list_notes(objects, refs)
  @test.assert_eq(notes.length(), 2)
}

///|
test "notes: remove note" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let commit_id = refs.resolve("refs/heads/main")
  guard commit_id is Some(cid) else { panic() }
  let _ = hub.add_note(
    objects, refs, clock, cid, "Temporary note", "alice@example.com", 1706745600L,
  )
  let before = hub.get_note(objects, refs, cid)
  assert_true(before is Some(_))
  hub.remove_note(objects, refs, clock, cid)
  let after = hub.get_note(objects, refs, cid)
  assert_true(after is None)
}

///|
test "notes: custom ns" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let commit_id = refs.resolve("refs/heads/main")
  guard commit_id is Some(cid) else { panic() }
  let _ = hub.add_note(
    objects,
    refs,
    clock,
    cid,
    "Pro tip: use --verbose flag",
    "alice@example.com",
    1706745600L,
    ns="tips",
  )
  let default_note = hub.get_note(objects, refs, cid)
  assert_true(default_note is None)
  let tips_note = hub.get_note(objects, refs, cid, ns="tips")
  assert_true(tips_note is Some(_))
}

///|
test "hub_record version round-trip" {
  let record = @bitx_hub.HubRecord::new(
    "hub/pr/1/meta",
    "pr",
    "some payload",
    "node-a",
    1706745600L,
    version=1,
  )
  let serialized = record.serialize()
  let parsed = @bitx_hub.parse_hub_record(serialized)
  @test.assert_eq(parsed.version, 1)
  @test.assert_eq(parsed.key, "hub/pr/1/meta")
  @test.assert_eq(parsed.kind, "pr")
  @test.assert_eq(parsed.node, "node-a")
}

///|
test "hub_record signature round-trip" {
  let record = @bitx_hub.HubRecord::new(
    "hub/pr/1/meta",
    "pr",
    "some payload",
    "node-a",
    1706745600L,
    signature=Some("deadbeef"),
  )
  let serialized = record.serialize()
  let parsed = @bitx_hub.parse_hub_record(serialized)
  @test.assert_eq(parsed.signature, Some("deadbeef"))
}

///|
test "hub_record version=0 backward compat" {
  // Manually construct text without version line
  let text =
    #|key hub/pr/1/meta
    #|kind pr
    #|clock
    #|timestamp 1706745600
    #|node node-a
    #|deleted 0
    #|
    #|payload data
  let parsed = @bitx_hub.parse_hub_record(text)
  @test.assert_eq(parsed.version, 0)
  @test.assert_eq(parsed.key, "hub/pr/1/meta")
}

///|
test "pr merge_commit round-trip" {
  let merge_id = @bit.ObjectId::from_hex(
    "abcdef0123456789abcdef0123456789abcdef01",
  ) catch {
    _ => panic()
  }
  let pr = @bitx_hub.PullRequest::new(
    "42",
    "Test PR",
    "Body",
    "refs/heads/feature",
    @bit.ObjectId::zero(),
    "refs/heads/main",
    @bit.ObjectId::zero(),
    "alice@example.com",
    1706745600L,
    1706832000L,
    @bitx_hub.PrState::Open,
    [],
    merge_commit=Some(merge_id),
  )
  let serialized = pr.serialize()
  let parsed = @bitx_hub.parse_legacy_pull_request(serialized) catch {
    _ => panic()
  }
  assert_true(parsed.merge_commit() is Some(_))
  guard parsed.merge_commit() is Some(mc) else { panic() }
  @test.assert_eq(mc.to_hex(), "abcdef0123456789abcdef0123456789abcdef01")
}

///|
test "pr merge_commit none round-trip" {
  let pr = @bitx_hub.PullRequest::new(
    "43",
    "No merge commit",
    "Body",
    "refs/heads/feature",
    @bit.ObjectId::zero(),
    "refs/heads/main",
    @bit.ObjectId::zero(),
    "bob@example.com",
    1706745600L,
    1706832000L,
    @bitx_hub.PrState::Open,
    [],
  )
  let serialized = pr.serialize()
  let parsed = @bitx_hub.parse_legacy_pull_request(serialized) catch {
    _ => panic()
  }
  assert_true(parsed.merge_commit() is None)
}

///|
test "pr: merge uses source_commit when source branch is missing" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let source_id = refs.resolve("refs/heads/feature")
  guard source_id is Some(sid) else { panic() }
  let target_id = refs.resolve("refs/heads/main")
  guard target_id is Some(tid) else { panic() }
  let pr = @bitx_hub.PullRequest::new(
    "9000",
    "Forked branch PR",
    "Body",
    "missing-fork-branch",
    sid,
    "refs/heads/main",
    tid,
    "contrib@example.com",
    1706745600L,
    1706832000L,
    @bitx_hub.PrState::Open,
    [],
    source_repo=Some("contrib/bit"),
    source_ref=Some("refs/heads/missing-fork-branch"),
  )
  let _ = hub.import_prs(objects, refs, clock, [pr])
  let result = hub.merge_pr(
    objects,
    refs,
    clock,
    "9000",
    "maintainer@example.com",
    strategy=@bitx_hub.PrMergeStrategy::Merge,
  )
  assert_true(result.success())
}

///|
test "signature: require_signed hides unsigned records" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let unsigned_hub = @bitx_hub.Hub::init(objects, refs)
  let strict_hub = @bitx_hub.Hub::init(
    objects,
    refs,
    signing_key=Some("k1"),
    require_signed=true,
  )
  let unsigned_pr = unsigned_hub.create_pr(
    objects, refs, clock, "Unsigned", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  strict_hub.reload_store(objects, refs)
  let strict_view = strict_hub.get_pr(objects, unsigned_pr.id())
  assert_true(strict_view is None)
  let signed_pr = strict_hub.create_pr(
    objects, refs, clock, "Signed", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let strict_signed = strict_hub.get_pr(objects, signed_pr.id())
  assert_true(strict_signed is Some(_))
}

///|
test "signature: wrong key hides signed records" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let writer = @bitx_hub.Hub::init(
    objects,
    refs,
    signing_key=Some("writer-key"),
    require_signed=true,
  )
  let reader = @bitx_hub.Hub::init(
    objects,
    refs,
    signing_key=Some("reader-key"),
    require_signed=true,
  )
  let pr = writer.create_pr(
    objects, refs, clock, "Signed", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  reader.reload_store(objects, refs)
  let seen = reader.get_pr(objects, pr.id())
  assert_true(seen is None)
}

///|
test "signature: require_signed without key rejects writes" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let strict = @bitx_hub.Hub::init(objects, refs, require_signed=true)
  ignore(
    strict.create_pr(
      objects, refs, clock, "Signed", "Body", "refs/heads/feature", "refs/heads/main",
      "alice@example.com",
    ) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("signing key"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "signature: require_signed hides unsigned proposal records" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let unsigned_hub = @bitx_hub.Hub::init(objects, refs)
  let strict_hub = @bitx_hub.Hub::init(
    objects,
    refs,
    signing_key=Some("k1"),
    require_signed=true,
  )
  let _ = unsigned_hub.propose_pr(
    objects, refs, clock, "Unsigned proposal", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  strict_hub.reload_store(objects, refs)
  let strict_view = strict_hub.list_pr_proposals(objects)
  @test.assert_eq(strict_view.length(), 0)
  let signed = strict_hub.propose_pr(
    objects, refs, clock, "Signed proposal", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  let strict_signed = strict_hub.list_pr_proposals(objects)
  @test.assert_eq(strict_signed.length(), 1)
  @test.assert_eq(strict_signed[0].id(), signed.id())
}

///|
test "signature: wrong key hides signed proposal records" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let writer = @bitx_hub.Hub::init(
    objects,
    refs,
    signing_key=Some("writer-key"),
    require_signed=true,
  )
  let reader = @bitx_hub.Hub::init(
    objects,
    refs,
    signing_key=Some("reader-key"),
    require_signed=true,
  )
  let _ = writer.propose_pr(
    objects, refs, clock, "Signed proposal", "Body", "refs/heads/feature", "refs/heads/main",
    "alice@example.com",
  )
  reader.reload_store(objects, refs)
  let seen = reader.list_pr_proposals(objects)
  @test.assert_eq(seen.length(), 0)
}

///|
test "signature: require_signed without key rejects proposal writes" {
  let (_fs, objects, refs, clock) = setup_repo_with_branch()
  let strict = @bitx_hub.Hub::init(objects, refs, require_signed=true)
  ignore(
    strict.propose_pr(
      objects, refs, clock, "Signed proposal", "Body", "refs/heads/feature", "refs/heads/main",
      "alice@example.com",
    ) catch {
      @bit.GitError::InvalidObject(message) => {
        assert_true(message.contains("signing key"))
        return ()
      }
      err => fail("unexpected error: \{err.to_string()}")
    },
  )
  fail("expected invalid object error")
}

///|
test "format: serialize and parse WorkItem with linked_issues" {
  let item = @bitx_hub.WorkItem::new(
    "w-linked-1",
    "Issue with cross-repo links",
    "Body text",
    "alice@example.com",
    1706745600L,
    1706832000L,
    @bitx_hub.WorkItemState::Open,
    labels=["feature"],
    linked_issues=["bit-vcs/other-repo#a1b2c3d4", "myteam/lib#deadbeef"],
  )
  let serialized = item.serialize()
  assert_true(serialized.contains("linked-issue bit-vcs/other-repo#a1b2c3d4"))
  assert_true(serialized.contains("linked-issue myteam/lib#deadbeef"))
  let parsed = @bitx_hub.parse_work_item(serialized)
  @test.assert_eq(parsed.linked_issues(), [
    "bit-vcs/other-repo#a1b2c3d4", "myteam/lib#deadbeef",
  ])
}

///|
test "format: serialize and parse Note" {
  let note = @bitx_hub.Note::new(
    @bit.ObjectId::zero(),
    "This is a helpful note.",
    "alice@example.com",
    1706745600L,
    ns="commits",
  )
  let serialized = note.serialize()
  let parsed = @bitx_hub.parse_note(serialized)
  @test.assert_eq(parsed.body(), "This is a helpful note.")
  @test.assert_eq(parsed.author(), "alice@example.com")
  @test.assert_eq(parsed.ns(), "commits")
}

///|
test "sync_link: serialize and parse roundtrip" {
  let link = @bitx_hub.SyncLink::new(
    "abc12345",
    "issue",
    "github",
    "owner/repo",
    remote_number=42,
    remote_node_id="I_kwDOxxx",
    last_pull_at=1774900000L,
    last_push_at=1774900000L,
    remote_updated_at=1774899000L,
  )
  let serialized = link.serialize()
  assert_true(serialized.contains("sync-link abc12345"))
  assert_true(serialized.contains("local-kind issue"))
  assert_true(serialized.contains("provider github"))
  assert_true(serialized.contains("repo owner/repo"))
  assert_true(serialized.contains("remote-number 42"))
  let parsed = @bitx_hub.parse_sync_link(serialized)
  @test.assert_eq(parsed.local_id(), "abc12345")
  @test.assert_eq(parsed.local_kind(), "issue")
  @test.assert_eq(parsed.provider(), "github")
  @test.assert_eq(parsed.repo(), "owner/repo")
  @test.assert_eq(parsed.remote_number(), 42)
  @test.assert_eq(parsed.remote_node_id(), "I_kwDOxxx")
  @test.assert_eq(parsed.last_pull_at(), 1774900000L)
  @test.assert_eq(parsed.last_push_at(), 1774900000L)
  @test.assert_eq(parsed.remote_updated_at(), 1774899000L)
}

///|
test "hub: create and get sync_link" {
  let (objects, refs, clock) = make_test_stores()
  let hub = @bitx_hub.Hub::init(objects, refs)
  let link = @bitx_hub.SyncLink::new(
    "issue-abc",
    "issue",
    "github",
    "owner/repo",
    remote_number=42,
    remote_node_id="I_kwDOxxx",
    last_pull_at=1774900000L,
    last_push_at=1774900000L,
    remote_updated_at=1774899000L,
  )
  hub.put_sync_link(objects, refs, clock, link)
  let retrieved = hub.get_sync_link(objects, "issue-abc", "github")
  assert_true(retrieved is Some(_))
  let retrieved = retrieved.unwrap()
  @test.assert_eq(retrieved.local_id(), "issue-abc")
  @test.assert_eq(retrieved.remote_number(), 42)
  @test.assert_eq(retrieved.repo(), "owner/repo")
}

///|
test "hub: list sync_links for repo" {
  let (objects, refs, clock) = make_test_stores()
  let hub = @bitx_hub.Hub::init(objects, refs)
  hub.put_sync_link(
    objects,
    refs,
    clock,
    @bitx_hub.SyncLink::new(
      "id-1",
      "issue",
      "github",
      "owner/repo",
      remote_number=1,
    ),
  )
  hub.put_sync_link(
    objects,
    refs,
    clock,
    @bitx_hub.SyncLink::new(
      "id-2",
      "pr",
      "github",
      "owner/repo",
      remote_number=2,
    ),
  )
  hub.put_sync_link(
    objects,
    refs,
    clock,
    @bitx_hub.SyncLink::new(
      "id-3",
      "issue",
      "github",
      "other/repo",
      remote_number=3,
    ),
  )
  let links = hub.list_sync_links(objects, repo="owner/repo")
  @test.assert_eq(links.length(), 2)
  let all_links = hub.list_sync_links(objects)
  @test.assert_eq(all_links.length(), 3)
}

///|
test "hub: find sync_link by remote number" {
  let (objects, refs, clock) = make_test_stores()
  let hub = @bitx_hub.Hub::init(objects, refs)
  hub.put_sync_link(
    objects,
    refs,
    clock,
    @bitx_hub.SyncLink::new(
      "id-1",
      "issue",
      "github",
      "owner/repo",
      remote_number=42,
    ),
  )
  let found = hub.find_sync_link_by_remote(objects, "github", "owner/repo", 42)
  assert_true(found is Some(_))
  @test.assert_eq(found.unwrap().local_id(), "id-1")
  let not_found = hub.find_sync_link_by_remote(
    objects, "github", "owner/repo", 99,
  )
  assert_true(not_found is None)
}

///|
test "github_types: parse GhIssue from JSON" {
  let json_str =
    #|{"number":42,"node_id":"I_kwDOxxx","title":"Bug report","body":"description","state":"open","user":{"login":"alice"},"labels":[{"name":"bug"}],"assignees":[{"login":"bob"}],"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-02T00:00:00Z"}
  let parsed = @json.parse(json_str)
  guard parsed is Json::Object(obj) else { abort("not object") }
  let issue = @bitx_hub.GhIssue::from_json(obj)
  @test.assert_eq(issue.number, 42)
  @test.assert_eq(issue.node_id, "I_kwDOxxx")
  @test.assert_eq(issue.title, "Bug report")
  @test.assert_eq(issue.state, "open")
  @test.assert_eq(issue.user, "alice")
  @test.assert_eq(issue.labels, ["bug"])
  @test.assert_eq(issue.assignees, ["bob"])
}

///|
test "github_types: parse GhComment from JSON" {
  let json_str =
    #|{"id":12345,"node_id":"IC_kwDOyyy","body":"comment text","user":{"login":"alice"},"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-02T00:00:00Z"}
  let parsed = @json.parse(json_str)
  guard parsed is Json::Object(obj) else { abort("not object") }
  let comment = @bitx_hub.GhComment::from_json(obj)
  @test.assert_eq(comment.id, 12345)
  @test.assert_eq(comment.body, "comment text")
  @test.assert_eq(comment.user, "alice")
}

///|
test "github_types: parse GhPullRequest from JSON" {
  let json_str =
    #|{"number":7,"node_id":"PR_kwDOzzz","title":"Add feature","body":"details","state":"closed","user":{"login":"dev"},"head":{"ref":"feature-branch","repo":{"full_name":"dev/repo"}},"base":{"ref":"main"},"labels":[{"name":"enhancement"}],"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-03T00:00:00Z","merged":true,"merged_at":"2026-01-03T00:00:00Z"}
  let parsed = @json.parse(json_str)
  guard parsed is Json::Object(obj) else { abort("not object") }
  let pr = @bitx_hub.GhPullRequest::from_json(obj)
  @test.assert_eq(pr.number, 7)
  @test.assert_eq(pr.node_id, "PR_kwDOzzz")
  @test.assert_eq(pr.title, "Add feature")
  @test.assert_eq(pr.state, "merged")
  @test.assert_eq(pr.user, "dev")
  @test.assert_eq(pr.head_ref, "feature-branch")
  @test.assert_eq(pr.head_repo, "dev/repo")
  @test.assert_eq(pr.base_ref, "main")
  @test.assert_eq(pr.labels, ["enhancement"])
  assert_true(pr.merged)
  @test.assert_eq(pr.merged_at, "2026-01-03T00:00:00Z")
}

///|
test "github_types: parse GhPullRequest open (not merged)" {
  let json_str =
    #|{"number":8,"node_id":"PR_kwDOaaa","title":"WIP","body":"","state":"open","user":{"login":"dev"},"head":{"ref":"wip","repo":{"full_name":"dev/repo"}},"base":{"ref":"main"},"labels":[],"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z","merged":false,"merged_at":null}
  let parsed = @json.parse(json_str)
  guard parsed is Json::Object(obj) else { abort("not object") }
  let pr = @bitx_hub.GhPullRequest::from_json(obj)
  @test.assert_eq(pr.number, 8)
  @test.assert_eq(pr.state, "open")
  assert_false(pr.merged)
}

///|
test "timestamp: parse ISO 8601 to unix" {
  let unix = @bitx_hub.parse_iso8601_to_unix("2026-01-15T10:30:45Z")
  @test.assert_eq(unix, 1768473045L)
}

///|
test "timestamp: parse ISO 8601 with timezone offset" {
  let unix = @bitx_hub.parse_iso8601_to_unix("2026-01-15T10:30:45+00:00")
  @test.assert_eq(unix, 1768473045L)
}

///|
test "timestamp: unix to ISO 8601" {
  let iso = @bitx_hub.unix_to_iso8601(1768473045L)
  @test.assert_eq(iso, "2026-01-15T10:30:45Z")
}

///|
test "timestamp: roundtrip" {
  let original = 1774900000L
  let iso = @bitx_hub.unix_to_iso8601(original)
  let back = @bitx_hub.parse_iso8601_to_unix(iso)
  @test.assert_eq(back, original)
}

///|
test "timestamp: empty string returns 0" {
  @test.assert_eq(@bitx_hub.parse_iso8601_to_unix(""), 0L)
}
