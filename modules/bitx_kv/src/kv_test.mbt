///|
// Test adapter: WorkingTree wrapping @fs.Fs
priv struct TestWorkingTree {
  fs : @fs.Fs
  backing_fs : &@bit.RepoFileSystem
  write_fs : &@bit.FileSystem
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn read_file(self, path) {
  self.fs.read_file(self.backing_fs, path)
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn write_file(self, path, data) {
  self.fs.write_file(path, data)
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn remove_file(self, path) {
  self.fs.remove_file(path)
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn is_file(self, path) {
  self.fs.is_file(self.backing_fs, path)
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn is_dir(self, path) {
  self.fs.is_dir(self.backing_fs, path)
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn readdir(self, path) {
  self.fs.readdir(self.backing_fs, path)
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn is_dirty(self) {
  self.fs.is_dirty()
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn rollback(self) {
  self.fs.rollback()
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn get_working_files(self) {
  self.fs.get_working_files()
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn snapshot(
  self,
  message,
  author,
  timestamp,
) {
  let snapshot = self.fs.snapshot(
    self.write_fs,
    self.backing_fs,
    message,
    author,
    timestamp,
  )
  snapshot.commit_id
}

///|
impl @lib.WorkingTree for TestWorkingTree with fn checkout(self, commit_id) {
  self.fs.checkout_snapshot(self.backing_fs, commit_id)
}

///|
// Test adapter: ObjectStore that reloads ObjectDb each time
priv struct TestObjectStore {
  backing_fs : &@bit.RepoFileSystem
  write_fs : &@bit.FileSystem
  git_dir : String
}

///|
// Test adapter: ObjectStore with filesystem-backed get() call counter
priv struct CountingTestObjectStore {
  backing_fs : &@bit.RepoFileSystem
  write_fs : &@bit.FileSystem
  git_dir : String
  counter_path : String
}

///|
impl @lib.ObjectStore for TestObjectStore with fn get(self, id) {
  let db = @lib.ObjectDb::load(self.backing_fs, self.git_dir)
  db.get(self.backing_fs, id)
}

///|
impl @lib.ObjectStore for TestObjectStore with fn put(self, obj_type, data) {
  @lib.write_loose_object(self.write_fs, self.git_dir, obj_type, data)
}

///|
impl @lib.ObjectStore for TestObjectStore with fn has(self, id) {
  let db = @lib.ObjectDb::load(self.backing_fs, self.git_dir) catch {
    _ => return false
  }
  let obj = db.get(self.backing_fs, id) catch { _ => return false }
  obj is Some(_)
}

///|
fn counter_touch(store : CountingTestObjectStore) -> Unit {
  let prev = store.backing_fs.read_file(store.counter_path) catch { _ => b"" }
  let next = prev.to_array()
  next.push(b'x')
  store.write_fs.write_file(store.counter_path, Bytes::from_array(next)) catch {
    _ => ()
  }
}

///|
impl @lib.ObjectStore for CountingTestObjectStore with fn get(self, id) {
  counter_touch(self)
  let db = @lib.ObjectDb::load(self.backing_fs, self.git_dir)
  db.get(self.backing_fs, id)
}

///|
impl @lib.ObjectStore for CountingTestObjectStore with fn put(
  self,
  obj_type,
  data,
) {
  @lib.write_loose_object(self.write_fs, self.git_dir, obj_type, data)
}

///|
impl @lib.ObjectStore for CountingTestObjectStore with fn has(self, id) {
  let db = @lib.ObjectDb::load(self.backing_fs, self.git_dir) catch {
    _ => return false
  }
  let obj = db.get(self.backing_fs, id) catch { _ => return false }
  obj is Some(_)
}

///|
fn make_test_kv(
  node_id : String,
  git_dir : String,
) -> (@bitx_kv.Kv, @bit.TestFs) raise @bit.GitError {
  let fs = @bit.TestFs::new()
  @lib.init_repo(fs, "/repo")
  let bitfs = @fs.Fs::empty(git_dir)
  let tree : TestWorkingTree = { fs: bitfs, backing_fs: fs, write_fs: fs, }
  let store : TestObjectStore = { backing_fs: fs, write_fs: fs, git_dir, }
  let kv = @bitx_kv.Kv::new(
    @bitx_kv.NodeId::new(node_id),
    tree,
    store,
    @bit.ObjectId::zero(),
  )
  (kv, fs)
}

///|
fn make_test_kv_simple(node_id : String) -> @bitx_kv.Kv {
  let fs = @bit.TestFs::new()
  let bitfs = @fs.Fs::empty("/repo/.git")
  let tree : TestWorkingTree = { fs: bitfs, backing_fs: fs, write_fs: fs, }
  let store : TestObjectStore = {
    backing_fs: fs,
    write_fs: fs,
    git_dir: "/repo/.git",
  }
  @bitx_kv.Kv::new(
    @bitx_kv.NodeId::new(node_id),
    tree,
    store,
    @bit.ObjectId::zero(),
  )
}

///|
fn make_counting_test_kv(
  node_id : String,
  git_dir : String,
) -> (@bitx_kv.Kv, @bit.TestFs, String) raise @bit.GitError {
  let fs = @bit.TestFs::new()
  @lib.init_repo(fs, "/repo")
  let bitfs = @fs.Fs::empty(git_dir)
  let tree : TestWorkingTree = { fs: bitfs, backing_fs: fs, write_fs: fs, }
  let counter_path = "/counter/get_calls"
  let store : CountingTestObjectStore = {
    backing_fs: fs,
    write_fs: fs,
    git_dir,
    counter_path,
  }
  let kv = @bitx_kv.Kv::new(
    @bitx_kv.NodeId::new(node_id),
    tree,
    store,
    @bit.ObjectId::zero(),
  )
  (kv, fs, counter_path)
}

///|
fn read_counter(fs : @bit.TestFs, counter_path : String) -> Int32 {
  let bytes = fs.read_file(counter_path) catch { _ => b"" }
  bytes.length()
}

///|
fn reset_counter(fs : @bit.TestFs, counter_path : String) -> Unit {
  fs.write_file(counter_path, b"")
}

///|
/// Tests for Kv
test "VectorClock: increment and merge" {
  let node1 = @bitx_kv.NodeId::new("node1")
  let node2 = @bitx_kv.NodeId::new("node2")
  let clock1 = @bitx_kv.VectorClock::new().increment(node1).increment(node1)
  let clock2 = @bitx_kv.VectorClock::new().increment(node2)
  // clock1 has node1=2, clock2 has node2=1
  @test.assert_eq(clock1.clocks.get("node1"), Some(2L))
  @test.assert_eq(clock2.clocks.get("node2"), Some(1L))
  // Merge
  let merged = clock1.merge(clock2)
  @test.assert_eq(merged.clocks.get("node1"), Some(2L))
  @test.assert_eq(merged.clocks.get("node2"), Some(1L))
}

///|
test "VectorClock: compare" {
  let node1 = @bitx_kv.NodeId::new("node1")
  let node2 = @bitx_kv.NodeId::new("node2")
  // clock1: {node1: 2}
  let clock1 = @bitx_kv.VectorClock::new().increment(node1).increment(node1)
  // clock2: {node1: 1}
  let clock2 = @bitx_kv.VectorClock::new().increment(node1)
  // clock1 is after clock2
  @test.assert_eq(clock1.compare(clock2), 1)
  @test.assert_eq(clock2.compare(clock1), -1)
  // Concurrent clocks
  let clock3 = @bitx_kv.VectorClock::new().increment(node2)
  @test.assert_eq(clock1.compare(clock3), 0) // Concurrent
}

///|
test "normalize_key" {
  // Test internal function via public API
  let db = make_test_kv_simple("test")
  // Leading and trailing slashes should be removed
  db.set("/path/to/key/", b"value")
  // The key should be stored as "path/to/key"
  let files = db.tree.get_working_files()
  assert_true(files.contains("path/to/key"))
}

///|
test "Kv: basic KV operations" {
  let db = make_test_kv_simple("test")
  // Set and get
  db.set("key1", b"value1")
  db.set("nested/path/key2", b"value2")
  let v1 = db.get("key1")
  @test.assert_eq(v1, Some(b"value1"))
  let v2 = db.get("nested/path/key2")
  @test.assert_eq(v2, Some(b"value2"))
  // Non-existent key
  let v3 = db.get("nonexistent")
  @test.assert_eq(v3, None)
  // Delete
  db.delete("key1")
  let v4 = db.get("key1")
  @test.assert_eq(v4, None)
}

///|
test "Kv: list keys" {
  let db = make_test_kv_simple("test")
  db.set("users/alice/name", b"Alice")
  db.set("users/alice/email", b"alice@example.com")
  db.set("users/bob/name", b"Bob")
  db.set("config/version", b"1.0")
  // List users
  let users = db.list("users")
  assert_true(users.contains("alice"))
  assert_true(users.contains("bob"))
  // List alice's keys
  let alice_keys = db.list("users/alice")
  assert_true(alice_keys.contains("name"))
  assert_true(alice_keys.contains("email"))
}

///|
test "Kv: gossip state" {
  let db = make_test_kv_simple("node1")
  let state = db.get_gossip_state(1000L)
  @test.assert_eq(state.node_id.id, "node1")
  @test.assert_eq(state.head, @bit.ObjectId::zero())
  @test.assert_eq(state.timestamp, 1000L)
}

///|
test "Kv: peer management" {
  let db = make_test_kv_simple("node1")
  // Add peers
  let peer1 : @bitx_kv.PeerInfo = {
    node_id: @bitx_kv.NodeId::new("peer1"),
    last_seen: 1000L,
    head: @bit.ObjectId::zero(),
    endpoint: "wss://peer1.example.com",
  }
  let peer2 : @bitx_kv.PeerInfo = {
    node_id: @bitx_kv.NodeId::new("peer2"),
    last_seen: 2000L,
    head: @bit.ObjectId::zero(),
    endpoint: "wss://peer2.example.com",
  }
  db.add_peer(peer1)
  db.add_peer(peer2)
  let peers = db.get_peers()
  @test.assert_eq(peers.length(), 2)
  // Remove peer
  let removed = db.remove_peer(@bitx_kv.NodeId::new("peer1"))
  assert_true(removed)
  let peers2 = db.get_peers()
  @test.assert_eq(peers2.length(), 1)
}

///|
test "Kv: select gossip peers" {
  let db = make_test_kv_simple("node1")
  // Add several peers
  for i = 0; i < 10; i = i + 1 {
    let peer : @bitx_kv.PeerInfo = {
      node_id: @bitx_kv.NodeId::new("peer" + i.to_string()),
      last_seen: i.to_int64() * 1000L,
      head: @bit.ObjectId::zero(),
      endpoint: "wss://peer" + i.to_string() + ".example.com",
    }
    db.add_peer(peer)
  }
  // Select 3 random peers
  let selected = db.select_gossip_peers(3, 12345L)
  @test.assert_eq(selected.length(), 3)
  // Select with different seed should give different result
  let selected2 = db.select_gossip_peers(3, 67890L)
  // At least one should be different (probabilistically)
  let same_count = {
    let mut count = 0
    for p1 in selected {
      for p2 in selected2 {
        if p1.node_id.id == p2.node_id.id {
          count = count + 1
        }
      }
    }
    count
  }
  // Not all should be the same
  assert_true(same_count < 3 || selected.length() < 3)
}

///|
fn peers_contains(peers : Array[@bitx_kv.PeerInfo], node_id : String) -> Bool {
  for peer in peers {
    if peer.node_id.id == node_id {
      return true
    }
  }
  false
}

///|
test "Kv: sync cursor roundtrip" {
  let db = make_test_kv_simple("node1")
  let peer : @bitx_kv.PeerInfo = {
    node_id: @bitx_kv.NodeId::new("peer1"),
    last_seen: 1000L,
    head: @bit.ObjectId::zero(),
    endpoint: "wss://peer1.example.com",
  }
  db.add_peer(peer)
  @test.assert_eq(db.get_peer_cursor(@bitx_kv.NodeId::new("peer1")), None)
  db.set_peer_cursor(@bitx_kv.NodeId::new("peer1"), 42L)
  @test.assert_eq(db.get_peer_cursor(@bitx_kv.NodeId::new("peer1")), Some(42L))
}

///|
test "Kv: failed peer is throttled until retry window" {
  let db = make_test_kv_simple("node1")
  let peer1 : @bitx_kv.PeerInfo = {
    node_id: @bitx_kv.NodeId::new("peer1"),
    last_seen: 1000L,
    head: @bit.ObjectId::zero(),
    endpoint: "wss://peer1.example.com",
  }
  let peer2 : @bitx_kv.PeerInfo = {
    node_id: @bitx_kv.NodeId::new("peer2"),
    last_seen: 1000L,
    head: @bit.ObjectId::zero(),
    endpoint: "wss://peer2.example.com",
  }
  db.add_peer(peer1)
  db.add_peer(peer2)
  db.record_peer_sync_result(@bitx_kv.NodeId::new("peer1"), false, 1000L)
  let early = db.select_gossip_peers(2, 123L, timestamp=1500L)
  assert_false(peers_contains(early, "peer1"))
  let late = db.select_gossip_peers(2, 123L, timestamp=2500L)
  assert_true(peers_contains(late, "peer1"))
}

///|
test "Kv: sync_round success increments peer cursor" {
  let db = make_test_kv_simple("node1")
  let peer : @bitx_kv.PeerInfo = {
    node_id: @bitx_kv.NodeId::new("peer1"),
    last_seen: 1000L,
    head: @bit.ObjectId::zero(),
    endpoint: "wss://peer1.example.com",
  }
  db.add_peer(peer)
  let mut saw_announce = false
  let result = db.sync_round(1, 11L, 1000L, fn(_peer, msg) {
    match msg {
      Announce(_) => saw_announce = true
      _ => ()
    }
    Ok(None)
  })
  assert_true(saw_announce)
  @test.assert_eq(result.selected, 1)
  @test.assert_eq(result.attempted, 1)
  @test.assert_eq(result.succeeded, 1)
  @test.assert_eq(result.failed, 0)
  @test.assert_eq(result.messages_sent, 1)
  @test.assert_eq(result.messages_received, 0)
  @test.assert_eq(db.get_peer_cursor(@bitx_kv.NodeId::new("peer1")), Some(1L))
}

///|
test "Kv: sync_round processes response and follow-up message" {
  let db = make_test_kv_simple("node1")
  let remote_head = @bit.ObjectId::from_hex(
    "1111111111111111111111111111111111111111",
  ) catch {
    _ => fail("invalid remote head")
  }
  let remote_state : @bitx_kv.GossipState = {
    node_id: @bitx_kv.NodeId::new("peer1"),
    head: remote_head,
    clock: @bitx_kv.VectorClock::new().increment(@bitx_kv.NodeId::new("peer1")),
    timestamp: 1000L,
  }
  let peer : @bitx_kv.PeerInfo = {
    node_id: @bitx_kv.NodeId::new("peer1"),
    last_seen: 1000L,
    head: remote_head,
    endpoint: "wss://peer1.example.com",
  }
  db.add_peer(peer)
  let mut call_count = 0
  let result = db.sync_round(1, 33L, 1000L, fn(_peer, _msg) {
    call_count += 1
    if call_count == 1 {
      Ok(Some(Announce(remote_state)))
    } else {
      Ok(None)
    }
  })
  @test.assert_eq(call_count, 2)
  @test.assert_eq(result.succeeded, 1)
  @test.assert_eq(result.failed, 0)
  @test.assert_eq(result.messages_sent, 2)
  @test.assert_eq(result.messages_received, 1)
}

///|
test "Kv: sync_round failure applies retry backoff" {
  let db = make_test_kv_simple("node1")
  let peer : @bitx_kv.PeerInfo = {
    node_id: @bitx_kv.NodeId::new("peer1"),
    last_seen: 1000L,
    head: @bit.ObjectId::zero(),
    endpoint: "wss://peer1.example.com",
  }
  db.add_peer(peer)
  let result = db.sync_round(1, 77L, 1000L, fn(_peer, _msg) {
    Err("network error")
  })
  @test.assert_eq(result.succeeded, 0)
  @test.assert_eq(result.failed, 1)
  @test.assert_eq(db.get_peer_cursor(@bitx_kv.NodeId::new("peer1")), None)
  let early = db.select_gossip_peers(1, 77L, timestamp=1500L)
  assert_false(peers_contains(early, "peer1"))
  let late = db.select_gossip_peers(1, 77L, timestamp=2500L)
  assert_true(peers_contains(late, "peer1"))
}

///|
test "Kv: commit and rollback" {
  let (db, _fs) = make_test_kv("test", "/repo/.git")
  // Make some changes
  db.set("key1", b"value1")
  db.set("key2", b"value2")
  assert_true(db.is_dirty())
  // Commit
  let commit_id = db.commit("Initial commit", 1000L)
  assert_false(db.is_dirty())
  assert_true(commit_id != @bit.ObjectId::zero())
  // Make more changes
  db.set("key3", b"value3")
  assert_true(db.is_dirty())
  // Rollback
  db.rollback()
  assert_false(db.is_dirty())
  // key3 should not exist
  let v3 = db.get("key3")
  @test.assert_eq(v3, None)
  // key1 and key2 should still exist (from commit)
  let v1 = db.get("key1")
  @test.assert_eq(v1, Some(b"value1"))
}

///|
test "Kv: serialize snapshot cache avoids repeated object reads when clean" {
  let (db, fs, counter_path) = make_counting_test_kv("test", "/repo/.git")
  db.set("a.txt", b"a")
  let _ = db.commit("c1", 1000L)
  reset_counter(fs, counter_path)
  let _ = db.serialize_snapshot(mode=TreeAndBlobOnly)
  let first = read_counter(fs, counter_path)
  let _ = db.serialize_snapshot(mode=TreeAndBlobOnly)
  let second = read_counter(fs, counter_path)
  assert_true(first > 0)
  @test.assert_eq(second, first)
  db.set("b.txt", b"b")
  let _ = db.commit("c2", 1001L)
  let _ = db.serialize_snapshot(mode=TreeAndBlobOnly)
  let third = read_counter(fs, counter_path)
  assert_true(third > second)
}

///|
test "Kv: serialize_snapshot_bytes cache avoids repeated object reads when clean" {
  let (db, fs, counter_path) = make_counting_test_kv("test", "/repo/.git")
  db.set("a.txt", b"a")
  let _ = db.commit("c1", 1000L)
  reset_counter(fs, counter_path)
  let _ = db.serialize_snapshot_bytes(mode=TreeAndBlobOnly)
  let first = read_counter(fs, counter_path)
  let _ = db.serialize_snapshot_bytes(mode=TreeAndBlobOnly)
  let second = read_counter(fs, counter_path)
  assert_true(first > 0)
  @test.assert_eq(second, first)
  db.set("b.txt", b"b")
  let _ = db.commit("c2", 1001L)
  let _ = db.serialize_snapshot_bytes(mode=TreeAndBlobOnly)
  let third = read_counter(fs, counter_path)
  assert_true(third > second)
}
