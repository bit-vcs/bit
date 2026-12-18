///| JS export bridge tests for `mizchi/bit/lib`.

///|
fn[T] js_exports_unwrap_ok(label : String, result : Result[T, String]) -> T {
  match result {
    Ok(value) => value
    Err(error) => abort("\{label}: \{error}")
  }
}

///|
fn js_exports_expect_err_contains(
  label : String,
  result : Result[String, String],
  expected : String,
) -> Unit {
  match result {
    Ok(value) => abort("\{label}: expected error, got success \{value}")
    Err(error) =>
      if !error.contains(expected) {
        abort("\{label}: expected '\{expected}' in '\{error}'")
      }
  }
}

///|
fn js_exports_parse_loose_header(raw : Bytes) -> (String, Int32) {
  let type_buf = StringBuilder()
  let mut i = 0
  while i < raw.length() && raw[i] != b' ' {
    type_buf.write_char(raw[i].to_int().unsafe_to_char())
    i += 1
  }
  i += 1
  while i < raw.length() && raw[i] != b'\x00' {
    i += 1
  }
  i += 1
  (type_buf.to_string(), i)
}

///|
let js_exports_test_private_key =
  #|-----BEGIN PRIVATE KEY-----
  #|MC4CAQAwBQYDK2VwBCIEIEYOzKBrnjy/eCL5x9n4fAniBKTxut5of1q69fXuIjc6
  #|-----END PRIVATE KEY-----

///|
let js_exports_test_principal = "signer@example.com"

///|
extern "js" fn js_exports_verify_ssh_signature_impl(
  public_key : String,
  principal : String,
  payload : String,
  signature : String,
) -> @js_async.Promise[String] =
  #| async (publicKey, principal, payload, signature) => {
  #|   const fs = await import('node:fs/promises');
  #|   const os = await import('node:os');
  #|   const path = await import('node:path');
  #|   const { spawnSync } = await import('node:child_process');
  #|   const tempDir = await fs.mkdtemp(path.join(os.tmpdir(), 'bit-js-sshsig-'));
  #|   const allowedSigners = path.join(tempDir, 'allowed_signers');
  #|   const sigPath = path.join(tempDir, 'payload.sig');
  #|   try {
  #|     await fs.writeFile(allowedSigners, `${principal} ${publicKey}\n`, 'utf8');
  #|     await fs.writeFile(sigPath, String(signature ?? ''), 'utf8');
  #|     const result = spawnSync(
  #|       'ssh-keygen',
  #|       ['-Y', 'verify', '-f', allowedSigners, '-I', String(principal ?? ''), '-n', 'git', '-s', sigPath],
  #|       { input: String(payload ?? ''), encoding: 'utf8' },
  #|     );
  #|     if (result.status !== 0) {
  #|       const stderr = String(result.stderr ?? '').trim();
  #|       const stdout = String(result.stdout ?? '').trim();
  #|       throw new Error(stderr || stdout || `ssh-keygen failed with status ${result.status}`);
  #|     }
  #|     return 'ok';
  #|   } finally {
  #|     await fs.rm(tempDir, { recursive: true, force: true });
  #|   }
  #| }

///|
async fn js_exports_verify_ssh_signature(
  public_key : String,
  principal : String,
  payload : String,
  signature : String,
) -> Unit raise @bit.GitError {
  ignore(
    js_exports_verify_ssh_signature_impl(
      public_key, principal, payload, signature,
    ).wait() catch {
      err =>
        raise @bit.GitError::InvalidObject(
          "ssh-keygen verify failed for js-generated signature: \{err}",
        )
    },
  )
}

///|
extern "js" fn js_exports_verify_git_commit_impl(
  host_id : Int32,
  repo_root : String,
  commit_id : String,
  principal : String,
  public_key : String,
) -> @js_async.Promise[String] =
  #| async (hostId, repoRoot, commitId, principal, publicKey) => {
  #|   const fs = await import('node:fs/promises');
  #|   const os = await import('node:os');
  #|   const path = await import('node:path');
  #|   const { spawnSync } = await import('node:child_process');
  #|   const state = globalThis.__bitGitJsState ??= { nextHostId: 1, hosts: new Map() };
  #|   const host = state.hosts.get(hostId);
  #|   if (!host) {
  #|     throw new Error(`bit-git js host ${hostId} not found`);
  #|   }
  #|   const normalizePath = (value) => {
  #|     if (value == null || value === '') return '/';
  #|     let normalized = String(value).replace(/\/+/g, '/');
  #|     if (!normalized.startsWith('/')) normalized = `/${normalized}`;
  #|     if (normalized.length > 1 && normalized.endsWith('/')) {
  #|       normalized = normalized.slice(0, -1);
  #|     }
  #|     return normalized;
  #|   };
  #|   const joinHostPath = (base, entry) => {
  #|     const normalizedBase = normalizePath(base);
  #|     if (normalizedBase === '/') return normalizePath(`/${entry}`);
  #|     return normalizePath(`${normalizedBase}/${entry}`);
  #|   };
  #|   const copyTree = async (hostPath, diskPath) => {
  #|     await fs.mkdir(diskPath, { recursive: true });
  #|     for (const entry of host.readdir(hostPath)) {
  #|       const childHostPath = joinHostPath(hostPath, entry);
  #|       const childDiskPath = path.join(diskPath, entry);
  #|       if (host.isDir(childHostPath)) {
  #|         await copyTree(childHostPath, childDiskPath);
  #|         continue;
  #|       }
  #|       const content = host.readFile(childHostPath);
  #|       await fs.mkdir(path.dirname(childDiskPath), { recursive: true });
  #|       await fs.writeFile(childDiskPath, content);
  #|     }
  #|   };
  #|   const tempDir = await fs.mkdtemp(path.join(os.tmpdir(), 'bit-js-git-verify-'));
  #|   const repoPath = path.join(tempDir, 'repo');
  #|   const allowedSigners = path.join(tempDir, 'allowed_signers');
  #|   try {
  #|     await copyTree(normalizePath(repoRoot), repoPath);
  #|     await fs.writeFile(allowedSigners, `${principal} ${publicKey}\n`, 'utf8');
  #|     const result = spawnSync(
  #|       'git',
  #|       [
  #|         '-c',
  #|         'gpg.format=ssh',
  #|         '-c',
  #|         `gpg.ssh.allowedSignersFile=${allowedSigners}`,
  #|         'verify-commit',
  #|         String(commitId ?? ''),
  #|       ],
  #|       { cwd: repoPath, encoding: 'utf8' },
  #|     );
  #|     if (result.status !== 0) {
  #|       const stderr = String(result.stderr ?? '').trim();
  #|       const stdout = String(result.stdout ?? '').trim();
  #|       throw new Error(stderr || stdout || `git verify-commit failed with status ${result.status}`);
  #|     }
  #|     return String(result.stdout ?? result.stderr ?? 'ok').trim() || 'ok';
  #|   } finally {
  #|     await fs.rm(tempDir, { recursive: true, force: true });
  #|   }
  #| }

///|
async fn js_exports_verify_git_commit(
  host_id : Int32,
  repo_root : String,
  commit_id : String,
  principal : String,
  public_key : String,
) -> Unit raise @bit.GitError {
  ignore(
    js_exports_verify_git_commit_impl(
      host_id, repo_root, commit_id, principal, public_key,
    ).wait() catch {
      err =>
        raise @bit.GitError::InvalidObject(
          "git verify-commit failed for js-generated signature: \{err}",
        )
    },
  )
}

///|
extern "js" fn js_exports_register_clone_fixture_transport(
  adv_hex : String,
  lsrefs_hex : String,
  fetch_hex : String,
) -> Int32 =
  #| (advHex, lsrefsHex, fetchHex) => {
  #|   const state = globalThis.__bitGitJsTransportState ??= { nextTransportId: 1, transports: new Map() };
  #|   const decodeHex = (hex) => {
  #|     const value = String(hex ?? "");
  #|     const length = Math.floor(value.length / 2);
  #|     const bytes = new Uint8Array(length);
  #|     for (let i = 0; i < length; i += 1) {
  #|       bytes[i] = Number.parseInt(value.slice(i * 2, i * 2 + 2), 16);
  #|     }
  #|     return bytes;
  #|   };
  #|   const decoder = new TextDecoder();
  #|   const calls = [];
  #|   const adv = decodeHex(advHex);
  #|   const lsrefs = decodeHex(lsrefsHex);
  #|   const fetch = decodeHex(fetchHex);
  #|   const transportId = state.nextTransportId++;
  #|   state.transports.set(transportId, {
  #|     calls,
  #|     async get(url) {
  #|       calls.push(`GET ${url}`);
  #|       return { status: 200, body: adv };
  #|     },
  #|     async post(url, body) {
  #|       calls.push(`POST ${url}`);
  #|       const text = decoder.decode(body ?? new Uint8Array());
  #|       if (text.includes("command=ls-refs")) {
  #|         return { status: 200, body: lsrefs };
  #|       }
  #|       if (text.includes("command=fetch") || text.includes("want ")) {
  #|         return { status: 200, body: fetch };
  #|       }
  #|       throw new Error(`unexpected clone transport payload: ${text}`);
  #|     },
  #|   });
  #|   return transportId;
  #| }

///|
extern "js" fn js_exports_transport_calls(
  transport_id : Int32,
) -> FixedArray[String] =
  #| (transportId) => {
  #|   const state = globalThis.__bitGitJsTransportState ??= { nextTransportId: 1, transports: new Map() };
  #|   const transport = state.transports.get(transportId);
  #|   return Array.isArray(transport?.calls) ? transport.calls.slice() : [];
  #| }

///|
extern "js" fn js_exports_drop_transport(transport_id : Int32) -> Unit =
  #| (transportId) => {
  #|   const state = globalThis.__bitGitJsTransportState ??= { nextTransportId: 1, transports: new Map() };
  #|   state.transports.delete(transportId);
  #| }

///|
let js_exports_clone_adv_v2_hex : String = "3030306576657273696f6e20320a303031636167656e743d6769742f322e35302e312d44617277696e0a303031336c732d726566733d756e626f726e0a3030323066657463683d7368616c6c6f7720776169742d666f722d646f6e650a303031327365727665722d6f7074696f6e0a303031376f626a6563742d666f726d61743d736861310a30303030"

///|
let js_exports_clone_lsrefs_hex : String = "303035303330633966323038616363373630313737336132396165663339343135376164663936306431303420484541442073796d7265662d7461726765743a726566732f68656164732f6d61696e0a303033643330633966323038616363373630313737336132396165663339343135376164663936306431303420726566732f68656164732f6d61696e0a30303030"

///|
let js_exports_clone_fetch_hex : String = "303030647061636b66696c650a30306435015041434b00000002000000039b09789c95cb310ac3300c40d1dda7f05e28b21ccb319492ab288ad208ea0682baf4f4cd15327d78f0fd508dccdc4874c1a57192512b4aa1194b66505cb58eb9e555e71af8ebdb7ec46e3fd92c3ece0e304cafcef6becbde9f31556a2513258c376800e1d46eee7a690af6310f7f8ae52e13a502789c33343030333151c848cdc9c9d72ba9286138c768a6caccbde2f64ab6ef61d3eae7cd593cc5cd0b00df740dbf36789ccb48cdc9c9e70200084b021f62c7bf336ea966f094470f354a76a0f737e13d30303036017a30303030"

///|
let js_exports_clone_fixture_commit : String = "30c9f208acc7601773a29aef394157adf960d104"

///|
async test "js exports: clone clones ssh remote via https smart transport" {
  let transport_id = js_exports_register_clone_fixture_transport(
    js_exports_clone_adv_v2_hex, js_exports_clone_lsrefs_hex, js_exports_clone_fetch_hex,
  )
  let host_id = js_create_memory_host()

  let result = js_exports_unwrap_ok(
    "clone",
    js_clone_remote(
      host_id, "/repo-clone", "git@github.com:user/repo.git", transport_id, true,
      0,
    ),
  )
  assert_eq(result.status, "cloned")
  assert_eq(result.commit_id, js_exports_clone_fixture_commit)
  assert_eq(result.refname, "refs/heads/main")
  assert_eq(
    js_exports_unwrap_ok(
      "read cloned file",
      js_host_read_string(host_id, "/repo-clone/hello.txt"),
    ),
    "hello\n",
  )
  assert_eq(
    js_exports_unwrap_ok(
      "origin url",
      js_get_remote_url(host_id, "/repo-clone", "origin"),
    ),
    "git@github.com:user/repo.git",
  )
  let calls = js_exports_transport_calls(transport_id)
  assert_true(
    calls.contains(
      "GET https://github.com/user/repo/info/refs?service=git-upload-pack",
    ),
  )
  assert_true(
    calls.contains("POST https://github.com/user/repo/git-upload-pack"),
  )

  js_destroy_host(host_id)
  js_exports_drop_transport(transport_id)
}

///|
test "js exports: memory host supports local git flow" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "hostWriteString",
    js_host_write_string(host_id, "/repo/hello.txt", "hello\n"),
  )

  let before_add = js_exports_unwrap_ok(
    "status before add",
    js_status(host_id, "/repo"),
  )
  assert_eq(before_add.untracked, ["hello.txt"])
  assert_eq(before_add.staged_added, [])

  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["hello.txt"]))

  let after_add = js_exports_unwrap_ok(
    "status after add",
    js_status(host_id, "/repo"),
  )
  assert_eq(after_add.staged_added, ["hello.txt"])
  assert_eq(after_add.untracked, [])

  let commit_id = js_exports_unwrap_ok(
    "commit",
    js_commit(
      host_id, "/repo", "initial commit", "Tester <tester@example.com>", 1700000000,
    ),
  )
  assert_true(commit_id.length() == 40)

  js_exports_unwrap_ok("checkoutB", js_checkout_b(host_id, "/repo", "feature"))

  let branches = js_exports_unwrap_ok(
    "branchList",
    js_branch_list(host_id, "/repo"),
  )
  let mut saw_feature = false
  let mut saw_main = false
  for branch in branches {
    if branch.name == "feature" {
      saw_feature = true
      assert_true(branch.is_current)
    }
    if branch.name == "main" {
      saw_main = true
    }
  }
  assert_true(saw_feature)
  assert_true(saw_main)

  let log_entries = js_exports_unwrap_ok("log", js_log(host_id, "/repo", 10))
  assert_eq(log_entries.length(), 1)
  assert_eq(log_entries[0].message, "initial commit")
  assert_eq(log_entries[0].author, "Tester <tester@example.com>")

  let head_text = js_exports_unwrap_ok(
    "hostReadString",
    js_host_read_string(host_id, "/repo/.git/HEAD"),
  )
  assert_eq(head_text, "ref: refs/heads/feature\n")

  js_destroy_host(host_id)
}

///|
test "js exports: memory host exposes file mtime" {
  let host_id = js_create_memory_host()
  js_exports_unwrap_ok(
    "hostWriteString",
    js_host_write_string(host_id, "/file.txt", "content"),
  )
  let fs = js_make_host_fs(host_id)
  let (seconds, nanoseconds) = @bit.RepoFileSystem::mtime(fs, "/file.txt")
  assert_true(seconds > 0)
  assert_true(nanoseconds >= 0 && nanoseconds < 1_000_000_000)
  js_destroy_host(host_id)
}

///|
test "js exports: signed commit stores gpgsig header" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "hostWriteString",
    js_host_write_string(host_id, "/repo/hello.txt", "hello\n"),
  )
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["hello.txt"]))

  let payload = js_exports_unwrap_ok(
    "buildCommitPayload",
    js_build_commit_payload(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
    ),
  )
  assert_true(payload.contains("tree "))
  assert_false(payload.contains("gpgsig "))

  let commit_id = js_exports_unwrap_ok(
    "commitSigned",
    js_commit_signed(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
      "-----BEGIN TEST SIGNATURE-----\nabc123\n-----END TEST SIGNATURE-----\n",
    ),
  )

  let fs = js_make_host_fs(host_id)
  let object_dir = String::unsafe_substring(commit_id, start=0, end=2)
  let object_file = String::unsafe_substring(
    commit_id,
    start=2,
    end=commit_id.length(),
  )
  let object_path = join_path(
    join_path("/repo/.git/objects", object_dir),
    object_file,
  )
  let compressed = @bit.RepoFileSystem::read_file(fs, object_path)
  let raw = @zlib.zlib_decompress(compressed)
  let (obj_type, content_start) = js_exports_parse_loose_header(raw)
  assert_eq(obj_type, "commit")
  let content = Bytes::from_array(
    FixedArray::makei(raw.length() - content_start, fn(i) {
      raw[content_start + i]
    }),
  )
  let text = @utf8.decode_lossy(content[:])
  assert_true(
    text.contains(
      "gpgsig -----BEGIN TEST SIGNATURE-----\n abc123\n -----END TEST SIGNATURE-----\n",
    ),
  )
  assert_true(text.contains("\n\nsigned commit\n"))

  js_destroy_host(host_id)
}

///|
test "js exports: checked signed commit stores gpgsig header" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "hostWriteString",
    js_host_write_string(host_id, "/repo/hello.txt", "hello\n"),
  )
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["hello.txt"]))

  let payload = js_exports_unwrap_ok(
    "buildCommitPayload",
    js_build_commit_payload(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
    ),
  )
  let commit_id = js_exports_unwrap_ok(
    "commitSignedChecked",
    js_commit_signed_checked(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
      payload, "-----BEGIN TEST SIGNATURE-----\nabc123\n-----END TEST SIGNATURE-----\n",
    ),
  )

  let fs = js_make_host_fs(host_id)
  let object_dir = String::unsafe_substring(commit_id, start=0, end=2)
  let object_file = String::unsafe_substring(
    commit_id,
    start=2,
    end=commit_id.length(),
  )
  let object_path = join_path(
    join_path("/repo/.git/objects", object_dir),
    object_file,
  )
  let compressed = @bit.RepoFileSystem::read_file(fs, object_path)
  let raw = @zlib.zlib_decompress(compressed)
  let (obj_type, content_start) = js_exports_parse_loose_header(raw)
  assert_eq(obj_type, "commit")
  let content = Bytes::from_array(
    FixedArray::makei(raw.length() - content_start, fn(i) {
      raw[content_start + i]
    }),
  )
  let text = @utf8.decode_lossy(content[:])
  assert_true(
    text.contains(
      "gpgsig -----BEGIN TEST SIGNATURE-----\n abc123\n -----END TEST SIGNATURE-----\n",
    ),
  )

  js_destroy_host(host_id)
}

///|
test "js exports: checked signed commit rejects stale payload" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write initial",
    js_host_write_string(host_id, "/repo/hello.txt", "hello\n"),
  )
  js_exports_unwrap_ok(
    "add initial",
    js_add_paths(host_id, "/repo", ["hello.txt"]),
  )

  let payload = js_exports_unwrap_ok(
    "buildCommitPayload",
    js_build_commit_payload(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
    ),
  )

  js_exports_unwrap_ok(
    "write updated",
    js_host_write_string(host_id, "/repo/hello.txt", "hello updated\n"),
  )
  js_exports_unwrap_ok(
    "add updated",
    js_add_paths(host_id, "/repo", ["hello.txt"]),
  )

  js_exports_expect_err_contains(
    "commitSignedChecked stale payload",
    js_commit_signed_checked(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
      payload, "-----BEGIN TEST SIGNATURE-----\nabc123\n-----END TEST SIGNATURE-----\n",
    ),
    "commit payload changed while signing",
  )

  js_destroy_host(host_id)
}

///|
test "js exports: checked signed commit rejects sha256 repo" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write config",
    js_host_write_string(
      host_id, "/repo/.git/config", "[core]\n\trepositoryformatversion = 1\n\tfilemode = true\n\tbare = false\n\tlogallrefupdates = true\n[extensions]\n\tobjectFormat = sha256\n\tcompatObjectFormat = sha1\n",
    ),
  )
  js_exports_unwrap_ok(
    "write file",
    js_host_write_string(host_id, "/repo/hello.txt", "hello\n"),
  )
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["hello.txt"]))

  let payload = js_exports_unwrap_ok(
    "buildCommitPayload",
    js_build_commit_payload(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
    ),
  )

  js_exports_expect_err_contains(
    "commitSignedChecked sha256 repo",
    js_commit_signed_checked(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
      payload, "-----BEGIN TEST SIGNATURE-----\nabc123\n-----END TEST SIGNATURE-----\n",
    ),
    "js commit signing only supports sha1 repositories",
  )

  js_destroy_host(host_id)
}

///|
async test "js exports: ssh ed25519 payload signature verifies with ssh-keygen" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write file",
    js_host_write_string(host_id, "/repo/hello.txt", "hello\n"),
  )
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["hello.txt"]))

  let payload = js_exports_unwrap_ok(
    "buildCommitPayload",
    js_build_commit_payload(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
    ),
  )
  let public_key = js_exports_unwrap_ok(
    "resolveSshEd25519PublicKey",
    js_resolve_ssh_ed25519_public_key(js_exports_test_private_key, ""),
  )
  assert_true(public_key.has_prefix("ssh-ed25519 "))
  let signature = js_exports_unwrap_ok(
    "signGitPayloadSshEd25519",
    js_sign_git_payload_ssh_ed25519(js_exports_test_private_key, payload),
  )
  assert_true(signature.contains("-----BEGIN SSH SIGNATURE-----"))
  js_exports_verify_ssh_signature(
    public_key, js_exports_test_principal, payload, signature,
  )

  js_destroy_host(host_id)
}

///|
async test "js exports: ssh ed25519 signing composes with checked commit" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write file",
    js_host_write_string(host_id, "/repo/hello.txt", "hello\n"),
  )
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["hello.txt"]))

  let payload = js_exports_unwrap_ok(
    "buildCommitPayload",
    js_build_commit_payload(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
    ),
  )
  let public_key = js_exports_unwrap_ok(
    "resolveSshEd25519PublicKey",
    js_resolve_ssh_ed25519_public_key(js_exports_test_private_key, ""),
  )
  let signature = js_exports_unwrap_ok(
    "signGitPayloadSshEd25519",
    js_sign_git_payload_ssh_ed25519(js_exports_test_private_key, payload),
  )
  let commit_id = js_exports_unwrap_ok(
    "commitSignedChecked",
    js_commit_signed_checked(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
      payload, signature,
    ),
  )

  let fs = js_make_host_fs(host_id)
  let object_dir = String::unsafe_substring(commit_id, start=0, end=2)
  let object_file = String::unsafe_substring(
    commit_id,
    start=2,
    end=commit_id.length(),
  )
  let object_path = join_path(
    join_path("/repo/.git/objects", object_dir),
    object_file,
  )
  let compressed = @bit.RepoFileSystem::read_file(fs, object_path)
  let raw = @zlib.zlib_decompress(compressed)
  let (obj_type, content_start) = js_exports_parse_loose_header(raw)
  assert_eq(obj_type, "commit")
  let content = Bytes::from_array(
    FixedArray::makei(raw.length() - content_start, fn(i) {
      raw[content_start + i]
    }),
  )
  let text = @utf8.decode_lossy(content[:])
  assert_true(text.contains("gpgsig -----BEGIN SSH SIGNATURE-----\n"))
  js_exports_verify_ssh_signature(
    public_key, js_exports_test_principal, payload, signature,
  )
  js_exports_verify_git_commit(
    host_id, "/repo", commit_id, js_exports_test_principal, public_key,
  )

  js_destroy_host(host_id)
}

///|
async test "js exports: verify ssh ed25519 payload accepts matching signature" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write file",
    js_host_write_string(host_id, "/repo/hello.txt", "hello\n"),
  )
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["hello.txt"]))

  let payload = js_exports_unwrap_ok(
    "buildCommitPayload",
    js_build_commit_payload(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
    ),
  )
  let public_key = js_exports_unwrap_ok(
    "resolveSshEd25519PublicKey",
    js_resolve_ssh_ed25519_public_key(js_exports_test_private_key, ""),
  )
  let signature = js_exports_unwrap_ok(
    "signGitPayloadSshEd25519",
    js_sign_git_payload_ssh_ed25519(js_exports_test_private_key, payload),
  )
  assert_true(
    js_exports_unwrap_ok(
      "verifyGitPayloadSshEd25519",
      js_verify_git_payload_ssh_ed25519(public_key, payload, signature),
    ),
  )
  assert_false(
    js_exports_unwrap_ok(
      "verifyGitPayloadSshEd25519 wrong payload",
      js_verify_git_payload_ssh_ed25519(
        public_key,
        payload + "tampered",
        signature,
      ),
    ),
  )

  js_destroy_host(host_id)
}

///|
async test "js exports: verify ssh ed25519 commit accepts signed commit" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write file",
    js_host_write_string(host_id, "/repo/hello.txt", "hello\n"),
  )
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["hello.txt"]))

  let payload = js_exports_unwrap_ok(
    "buildCommitPayload",
    js_build_commit_payload(
      host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
    ),
  )
  let public_key = js_exports_unwrap_ok(
    "resolveSshEd25519PublicKey",
    js_resolve_ssh_ed25519_public_key(js_exports_test_private_key, ""),
  )
  let signature = js_exports_unwrap_ok(
    "signGitPayloadSshEd25519",
    js_sign_git_payload_ssh_ed25519(js_exports_test_private_key, payload),
  )
  ignore(
    js_exports_unwrap_ok(
      "commitSignedChecked",
      js_commit_signed_checked(
        host_id, "/repo", "signed commit", "Signer <signer@example.com>", 1700000000,
        payload, signature,
      ),
    ),
  )

  assert_true(
    js_exports_unwrap_ok(
      "verifyCommitSshEd25519",
      js_verify_commit_ssh_ed25519(host_id, "/repo", "HEAD", public_key),
    ),
  )
  assert_false(
    js_exports_unwrap_ok(
      "verifyCommitSshEd25519 wrong key",
      js_verify_commit_ssh_ed25519(
        host_id, "/repo", "HEAD", "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKrq4Q6Q5lM6R5i2uY1v3f6hM1dYkN0zPpLxjW0l8M4W wrong@example.com",
      ),
    ),
  )

  js_destroy_host(host_id)
}

///|
test "js exports: merge merges another branch by refname" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write base",
    js_host_write_string(
      host_id, "/repo/file.txt", "line1\nline2\nline3\nline4\n",
    ),
  )
  js_exports_unwrap_ok("add base", js_add_paths(host_id, "/repo", ["file.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit base",
      js_commit(
        host_id, "/repo", "base", "Tester <tester@example.com>", 1700000000,
      ),
    ),
  )

  js_exports_unwrap_ok("checkoutB", js_checkout_b(host_id, "/repo", "feature"))
  js_exports_unwrap_ok(
    "write feature",
    js_host_write_string(
      host_id, "/repo/file.txt", "line1\nfeature\nline3\nline4\n",
    ),
  )
  js_exports_unwrap_ok(
    "add feature",
    js_add_paths(host_id, "/repo", ["file.txt"]),
  )
  ignore(
    js_exports_unwrap_ok(
      "commit feature",
      js_commit(
        host_id, "/repo", "feature commit", "Tester <tester@example.com>", 1700000001,
      ),
    ),
  )

  js_exports_unwrap_ok("checkout main", js_checkout(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write main",
    js_host_write_string(
      host_id, "/repo/file.txt", "line1\nline2\nline3\nmain\n",
    ),
  )
  js_exports_unwrap_ok("add main", js_add_paths(host_id, "/repo", ["file.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit main",
      js_commit(
        host_id, "/repo", "main commit", "Tester <tester@example.com>", 1700000002,
      ),
    ),
  )

  let merge_result = js_exports_unwrap_ok(
    "merge",
    js_merge(
      host_id, "/repo", "feature", "merge feature", "Tester <tester@example.com>",
      1700000003,
    ),
  )
  assert_eq(merge_result.status, "merged")
  assert_true(merge_result.commit_id.length() == 40)
  assert_eq(merge_result.conflicts, [])
  assert_eq(
    js_exports_unwrap_ok(
      "merged file",
      js_host_read_string(host_id, "/repo/file.txt"),
    ),
    "line1\nfeature\nline3\nmain\n",
  )

  let log_entries = js_exports_unwrap_ok("log", js_log(host_id, "/repo", 3))
  assert_eq(log_entries[0].message, "merge feature")

  js_destroy_host(host_id)
}

///|
async test "js exports: rebase start rebases current branch onto upstream refname" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write a",
    js_host_write_string(host_id, "/repo/a.txt", "A\n"),
  )
  js_exports_unwrap_ok("add a", js_add_paths(host_id, "/repo", ["a.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit a",
      js_commit(
        host_id, "/repo", "A", "Tester <tester@example.com>", 1700000000,
      ),
    ),
  )

  js_exports_unwrap_ok(
    "checkoutB topic",
    js_checkout_b(host_id, "/repo", "topic"),
  )
  js_exports_unwrap_ok(
    "write d",
    js_host_write_string(host_id, "/repo/d.txt", "D\n"),
  )
  js_exports_unwrap_ok("add d", js_add_paths(host_id, "/repo", ["d.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit d",
      js_commit(
        host_id, "/repo", "D", "Tester <tester@example.com>", 1700000001,
      ),
    ),
  )
  js_exports_unwrap_ok(
    "write e",
    js_host_write_string(host_id, "/repo/e.txt", "E\n"),
  )
  js_exports_unwrap_ok("add e", js_add_paths(host_id, "/repo", ["e.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit e",
      js_commit(
        host_id, "/repo", "E", "Tester <tester@example.com>", 1700000002,
      ),
    ),
  )

  js_exports_unwrap_ok("checkout main", js_checkout(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write b",
    js_host_write_string(host_id, "/repo/b.txt", "B\n"),
  )
  js_exports_unwrap_ok("add b", js_add_paths(host_id, "/repo", ["b.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit b",
      js_commit(
        host_id, "/repo", "B", "Tester <tester@example.com>", 1700000003,
      ),
    ),
  )
  js_exports_unwrap_ok(
    "write c",
    js_host_write_string(host_id, "/repo/c.txt", "C\n"),
  )
  js_exports_unwrap_ok("add c", js_add_paths(host_id, "/repo", ["c.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit c",
      js_commit(
        host_id, "/repo", "C", "Tester <tester@example.com>", 1700000004,
      ),
    ),
  )

  js_exports_unwrap_ok("checkout topic", js_checkout(host_id, "/repo", "topic"))
  let rebase_result = js_exports_unwrap_ok(
    "rebaseStart",
    js_rebase_start(host_id, "/repo", "main"),
  )
  assert_eq(rebase_result.status, "complete")
  assert_true(rebase_result.commit_id.length() == 40)
  assert_eq(rebase_result.conflicts, [])
  assert_eq(
    js_exports_unwrap_ok("read b", js_host_read_string(host_id, "/repo/b.txt")),
    "B\n",
  )
  assert_eq(
    js_exports_unwrap_ok("read c", js_host_read_string(host_id, "/repo/c.txt")),
    "C\n",
  )
  assert_eq(
    js_exports_unwrap_ok("read d", js_host_read_string(host_id, "/repo/d.txt")),
    "D\n",
  )
  assert_eq(
    js_exports_unwrap_ok("read e", js_host_read_string(host_id, "/repo/e.txt")),
    "E\n",
  )

  js_destroy_host(host_id)
}

///|
test "js exports: rev-parse tags reset restore remotes and branch rename" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write a",
    js_host_write_string(host_id, "/repo/a.txt", "one\n"),
  )
  js_exports_unwrap_ok("add a", js_add_paths(host_id, "/repo", ["a.txt"]))
  let first = js_exports_unwrap_ok(
    "commit first",
    js_commit(
      host_id, "/repo", "first", "Tester <tester@example.com>", 1700000100,
    ),
  )

  let head = js_exports_unwrap_ok(
    "revParse HEAD",
    js_rev_parse(host_id, "/repo", "HEAD"),
  )
  assert_eq(head, first)

  let refs = js_exports_unwrap_ok("showRef", js_show_ref(host_id, "/repo"))
  let mut saw_main = false
  for ref_info in refs {
    if ref_info.name == "refs/heads/main" {
      saw_main = true
      assert_eq(ref_info.id, first)
    }
  }
  assert_true(saw_main)

  js_exports_unwrap_ok(
    "write config",
    js_host_write_string(
      host_id, "/repo/.git/config", "[remote \"origin\"]\n\turl = https://example.com/repo.git\n",
    ),
  )
  assert_eq(
    js_exports_unwrap_ok("listRemotes", js_list_remotes(host_id, "/repo")),
    ["origin"],
  )
  assert_eq(
    js_exports_unwrap_ok(
      "getRemoteUrl",
      js_get_remote_url(host_id, "/repo", "origin"),
    ),
    "https://example.com/repo.git",
  )

  js_exports_unwrap_ok(
    "branchCreate",
    js_branch_create(host_id, "/repo", "topic"),
  )
  js_exports_unwrap_ok(
    "branchRename",
    js_branch_rename(
      host_id, "/repo", "topic", "renamed", false, "Tester", "tester@example.com",
      1700000101, "+0000",
    ),
  )
  let branches = js_exports_unwrap_ok(
    "branchList",
    js_branch_list(host_id, "/repo"),
  )
  let mut saw_renamed = false
  let mut saw_topic = false
  for branch in branches {
    if branch.name == "renamed" {
      saw_renamed = true
    }
    if branch.name == "topic" {
      saw_topic = true
    }
  }
  assert_true(saw_renamed)
  assert_false(saw_topic)

  js_exports_unwrap_ok(
    "tagCreateLightweight",
    js_tag_create_lightweight(host_id, "/repo", "v1", "HEAD"),
  )
  js_exports_unwrap_ok(
    "tagCreateAnnotated",
    js_tag_create_annotated(
      host_id, "/repo", "release", "HEAD", "release tag", "Tester <tester@example.com>",
      1700000102,
    ),
  )
  let tags = js_exports_unwrap_ok("tagList", js_tag_list(host_id, "/repo"))
  assert_true(tags.length() == 2)
  assert_true(tags.contains("release"))
  assert_true(tags.contains("v1"))
  assert_eq(
    js_exports_unwrap_ok(
      "revParse release^{commit}",
      js_rev_parse(host_id, "/repo", "release^{commit}"),
    ),
    first,
  )
  js_exports_unwrap_ok("tagDelete", js_tag_delete(host_id, "/repo", "v1"))
  assert_eq(
    js_exports_unwrap_ok("tagList after delete", js_tag_list(host_id, "/repo")),
    ["release"],
  )

  js_exports_unwrap_ok(
    "write worktree",
    js_host_write_string(host_id, "/repo/a.txt", "working\n"),
  )
  js_exports_unwrap_ok(
    "restorePaths",
    js_restore_paths(host_id, "/repo", ["a.txt"]),
  )
  assert_eq(
    js_exports_unwrap_ok(
      "read restored",
      js_host_read_string(host_id, "/repo/a.txt"),
    ),
    "one\n",
  )

  js_exports_unwrap_ok(
    "write second",
    js_host_write_string(host_id, "/repo/a.txt", "two\n"),
  )
  js_exports_unwrap_ok("add second", js_add_paths(host_id, "/repo", ["a.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit second",
      js_commit(
        host_id, "/repo", "second", "Tester <tester@example.com>", 1700000103,
      ),
    ),
  )
  assert_eq(
    js_exports_unwrap_ok("reset", js_reset(host_id, "/repo", "HEAD^", "hard")),
    first,
  )
  assert_eq(
    js_exports_unwrap_ok(
      "read reset",
      js_host_read_string(host_id, "/repo/a.txt"),
    ),
    "one\n",
  )
  assert_eq(
    js_exports_unwrap_ok(
      "revParse HEAD after reset",
      js_rev_parse(host_id, "/repo", "HEAD"),
    ),
    first,
  )

  js_destroy_host(host_id)
}

///|
async test "js exports: stash diff and cherry-pick" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init repo", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write base",
    js_host_write_string(host_id, "/repo/a.txt", "base\n"),
  )
  js_exports_unwrap_ok("add base", js_add_paths(host_id, "/repo", ["a.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit base",
      js_commit(
        host_id, "/repo", "base", "Tester <tester@example.com>", 1700000200,
      ),
    ),
  )

  js_exports_unwrap_ok(
    "write working",
    js_host_write_string(host_id, "/repo/a.txt", "working\n"),
  )
  let worktree_diff = js_exports_unwrap_ok(
    "diffWorktree",
    js_diff_worktree(host_id, "/repo"),
  )
  assert_true(worktree_diff.contains("diff --git a/a.txt b/a.txt"))
  let worktree_stat = js_exports_unwrap_ok(
    "diffWorktreeStat",
    js_diff_worktree_stat(host_id, "/repo"),
  )
  assert_true(worktree_stat[0].contains("a.txt"))

  let stash_id = js_exports_unwrap_ok(
    "stashPush",
    js_stash_push(
      host_id, "/repo", "save working", "Tester <tester@example.com>", 1700000201,
    ),
  )
  assert_true(stash_id.length() == 40)
  let stash_entries = js_exports_unwrap_ok(
    "stashList",
    js_stash_list(host_id, "/repo"),
  )
  assert_eq(stash_entries.length(), 1)
  assert_true(stash_entries[0].message.contains("save working"))
  assert_eq(
    js_exports_unwrap_ok(
      "read after stash",
      js_host_read_string(host_id, "/repo/a.txt"),
    ),
    "base\n",
  )

  js_exports_unwrap_ok("stashApply", js_stash_apply(host_id, "/repo", 0, false))
  assert_eq(
    js_exports_unwrap_ok(
      "read after apply",
      js_host_read_string(host_id, "/repo/a.txt"),
    ),
    "working\n",
  )
  js_exports_unwrap_ok("add working", js_add_paths(host_id, "/repo", ["a.txt"]))
  let index_diff = js_exports_unwrap_ok(
    "diffIndex",
    js_diff_index(host_id, "/repo"),
  )
  assert_true(index_diff.contains("diff --git a/a.txt b/a.txt"))
  let index_stat = js_exports_unwrap_ok(
    "diffIndexStat",
    js_diff_index_stat(host_id, "/repo"),
  )
  assert_true(index_stat[index_stat.length() - 1].contains("1 file(s) changed"))
  js_exports_unwrap_ok("stashDrop", js_stash_drop(host_id, "/repo", 0))
  assert_eq(
    js_exports_unwrap_ok(
      "stashList after drop",
      js_stash_list(host_id, "/repo"),
    ).length(),
    0,
  )

  js_exports_unwrap_ok("init pick", js_git_init(host_id, "/pick", "main"))
  js_exports_unwrap_ok(
    "write pick base",
    js_host_write_string(host_id, "/pick/base.txt", "base\n"),
  )
  js_exports_unwrap_ok(
    "add pick base",
    js_add_paths(host_id, "/pick", ["base.txt"]),
  )
  ignore(
    js_exports_unwrap_ok(
      "commit pick base",
      js_commit(
        host_id, "/pick", "base", "Tester <tester@example.com>", 1700000300,
      ),
    ),
  )
  js_exports_unwrap_ok(
    "checkoutB feature",
    js_checkout_b(host_id, "/pick", "feature"),
  )
  js_exports_unwrap_ok(
    "write side",
    js_host_write_string(host_id, "/pick/side.txt", "side\n"),
  )
  js_exports_unwrap_ok("add side", js_add_paths(host_id, "/pick", ["side.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit side",
      js_commit(
        host_id, "/pick", "side", "Tester <tester@example.com>", 1700000301,
      ),
    ),
  )
  js_exports_unwrap_ok("checkout main", js_checkout(host_id, "/pick", "main"))
  let cherry_pick_result = js_exports_unwrap_ok(
    "cherryPick",
    js_cherry_pick(
      host_id, "/pick", "feature", "Tester <tester@example.com>", 1700000302, false,
      "", "",
    ),
  )
  assert_eq(cherry_pick_result.status, "success")
  assert_true(cherry_pick_result.commit_id.length() == 40)
  assert_eq(
    js_exports_unwrap_ok(
      "read cherry-picked",
      js_host_read_string(host_id, "/pick/side.txt"),
    ),
    "side\n",
  )

  js_destroy_host(host_id)
}

///|
async test "js exports: status text amend switch branch and remote verbose" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "write a",
    js_host_write_string(host_id, "/repo/a.txt", "one\n"),
  )
  let initial_status_text = js_exports_unwrap_ok(
    "statusText initial",
    js_status_text(host_id, "/repo"),
  )
  assert_true(initial_status_text.contains("On branch main"))
  assert_true(initial_status_text.contains("No commits yet"))

  js_exports_unwrap_ok("add a", js_add_paths(host_id, "/repo", ["a.txt"]))
  let staged_status_text = js_exports_unwrap_ok(
    "statusText staged",
    js_status_text(host_id, "/repo"),
  )
  assert_true(staged_status_text.contains("Changes to be committed"))
  ignore(
    js_exports_unwrap_ok(
      "commit",
      js_commit(
        host_id, "/repo", "first", "Tester <tester@example.com>", 1700000400,
      ),
    ),
  )

  js_exports_unwrap_ok(
    "switchBranch feature",
    js_switch_branch(host_id, "/repo", "feature", true, true),
  )
  let feature_head = js_exports_unwrap_ok(
    "head feature",
    js_host_read_string(host_id, "/repo/.git/HEAD"),
  )
  assert_eq(feature_head, "ref: refs/heads/feature\n")

  js_exports_unwrap_ok(
    "write feature",
    js_host_write_string(host_id, "/repo/a.txt", "feature\n"),
  )
  js_exports_unwrap_ok("add feature", js_add_paths(host_id, "/repo", ["a.txt"]))
  ignore(
    js_exports_unwrap_ok(
      "commit feature",
      js_commit(
        host_id, "/repo", "feature", "Tester <tester@example.com>", 1700000401,
      ),
    ),
  )
  let original_head = js_exports_unwrap_ok(
    "head before amend",
    js_rev_parse(host_id, "/repo", "HEAD"),
  )
  let amended = js_exports_unwrap_ok(
    "commitAmend",
    js_commit_amend(
      host_id, "/repo", "feature amended", "Tester <tester@example.com>", 1700000402,
      "Tester <tester@example.com>", 1700000402, "+0000", "UTF-8", "", "",
    ),
  )
  assert_true(amended.length() == 40)
  assert_true(amended != original_head)
  let log_entries = js_exports_unwrap_ok("log", js_log(host_id, "/repo", 2))
  assert_eq(log_entries[0].message, "feature amended")

  js_exports_unwrap_ok(
    "switchBranch main",
    js_switch_branch(host_id, "/repo", "main", false, true),
  )
  assert_eq(
    js_exports_unwrap_ok(
      "read main file",
      js_host_read_string(host_id, "/repo/a.txt"),
    ),
    "one\n",
  )

  js_exports_unwrap_ok(
    "write config",
    js_host_write_string(
      host_id, "/repo/.git/config", "[remote \"origin\"]\n\turl = https://example.com/fetch.git\n\tpushurl = https://example.com/push.git\n",
    ),
  )
  let remotes = js_exports_unwrap_ok(
    "listRemotesVerbose",
    js_list_remotes_verbose(host_id, "/repo"),
  )
  assert_eq(remotes.length(), 2)
  assert_eq(remotes[0].name, "origin")
  assert_true(remotes[0].value.contains("(fetch)"))
  assert_true(remotes[1].value.contains("(push)"))

  js_destroy_host(host_id)
}

///|
test "js exports: sparse checkout flow" {
  let host_id = js_create_memory_host()

  js_exports_unwrap_ok("init sparse", js_git_init(host_id, "/sparse", "main"))
  js_exports_unwrap_ok(
    "write keep",
    js_host_write_string(host_id, "/sparse/keep/file.txt", "keep\n"),
  )
  js_exports_unwrap_ok(
    "write skip",
    js_host_write_string(host_id, "/sparse/skip/file.txt", "skip\n"),
  )
  js_exports_unwrap_ok(
    "add sparse",
    js_add_paths(host_id, "/sparse", ["keep/file.txt", "skip/file.txt"]),
  )
  ignore(
    js_exports_unwrap_ok(
      "commit sparse",
      js_commit(
        host_id, "/sparse", "base", "Tester <tester@example.com>", 1700000500,
      ),
    ),
  )

  js_exports_unwrap_ok(
    "sparseCheckoutInit",
    js_sparse_checkout_init(host_id, "/sparse", false),
  )
  js_exports_unwrap_ok(
    "sparseCheckoutSet",
    js_sparse_checkout_set(host_id, "/sparse", ["keep"]),
  )
  assert_true(
    js_exports_unwrap_ok(
      "sparseCheckoutEnabled",
      js_sparse_checkout_enabled(host_id, "/sparse"),
    ),
  )
  assert_false(
    js_exports_unwrap_ok(
      "sparseCheckoutConeEnabled",
      js_sparse_checkout_cone_enabled(host_id, "/sparse"),
    ),
  )
  assert_eq(
    js_exports_unwrap_ok(
      "sparseDisplayPatterns",
      js_sparse_checkout_display_patterns(host_id, "/sparse"),
    ),
    ["keep"],
  )
  assert_true(
    js_exports_unwrap_ok(
      "read keep",
      js_host_read_string(host_id, "/sparse/keep/file.txt"),
    ) ==
    "keep\n",
  )
  assert_true(
    js_exports_unwrap_ok(
      "status after sparse set",
      js_status(host_id, "/sparse"),
    ).unstaged_deleted.contains("skip/file.txt"),
  )

  js_exports_unwrap_ok(
    "sparseCheckoutAdd",
    js_sparse_checkout_add(host_id, "/sparse", ["skip"]),
  )
  let patterns_after_add = js_exports_unwrap_ok(
    "sparseDisplayPatterns after add",
    js_sparse_checkout_display_patterns(host_id, "/sparse"),
  )
  assert_true(patterns_after_add.contains("keep"))
  assert_true(patterns_after_add.contains("skip"))
  js_exports_unwrap_ok(
    "sparseCheckoutReapply",
    js_sparse_checkout_reapply(host_id, "/sparse"),
  )
  assert_eq(
    js_exports_unwrap_ok(
      "read skip",
      js_host_read_string(host_id, "/sparse/skip/file.txt"),
    ),
    "skip\n",
  )

  js_exports_unwrap_ok(
    "sparseCheckoutDisable",
    js_sparse_checkout_disable(host_id, "/sparse"),
  )
  assert_false(
    js_exports_unwrap_ok(
      "sparseCheckoutEnabled after disable",
      js_sparse_checkout_enabled(host_id, "/sparse"),
    ),
  )
  let patterns = js_exports_unwrap_ok(
    "sparseCheckoutPatterns",
    js_sparse_checkout_patterns(host_id, "/sparse"),
  )
  assert_true(patterns.length() > 0)
  assert_eq(
    js_exports_unwrap_ok(
      "read skip after disable",
      js_host_read_string(host_id, "/sparse/skip/file.txt"),
    ),
    "skip\n",
  )

  js_destroy_host(host_id)
}

///|
test "js exports: log oneline returns short hash and subject" {
  let host_id = js_create_memory_host()
  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "hostWriteString",
    js_host_write_string(host_id, "/repo/a.txt", "a\n"),
  )
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["a.txt"]))
  let _ = js_exports_unwrap_ok(
    "commit",
    js_commit(
      host_id, "/repo", "first subject", "Tester <t@example.com>", 1700000000,
    ),
  )
  let lines = js_exports_unwrap_ok(
    "logOneline",
    js_log_oneline(host_id, "/repo", 10),
  )
  assert_eq(lines.length(), 1)
  // "<7-hex-short> first subject"
  assert_true(lines[0].has_suffix(" first subject"))
  assert_eq(lines[0].length(), 7 + 1 + 13)
  js_destroy_host(host_id)
}

///|
test "js exports: merge-base finds common ancestor and reports is-ancestor" {
  let host_id = js_create_memory_host()
  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "w1",
    js_host_write_string(host_id, "/repo/a.txt", "a\n"),
  )
  js_exports_unwrap_ok("add1", js_add_paths(host_id, "/repo", ["a.txt"]))
  let a = js_exports_unwrap_ok(
    "commit A",
    js_commit(host_id, "/repo", "A", "T <t@e.com>", 1700000000),
  )
  js_exports_unwrap_ok("checkoutB", js_checkout_b(host_id, "/repo", "feature"))
  js_exports_unwrap_ok(
    "w2",
    js_host_write_string(host_id, "/repo/b.txt", "b\n"),
  )
  js_exports_unwrap_ok("add2", js_add_paths(host_id, "/repo", ["b.txt"]))
  let b = js_exports_unwrap_ok(
    "commit B",
    js_commit(host_id, "/repo", "B", "T <t@e.com>", 1700000100),
  )
  js_exports_unwrap_ok("checkout main", js_checkout(host_id, "/repo", "main"))
  js_exports_unwrap_ok(
    "w3",
    js_host_write_string(host_id, "/repo/c.txt", "c\n"),
  )
  js_exports_unwrap_ok("add3", js_add_paths(host_id, "/repo", ["c.txt"]))
  let c = js_exports_unwrap_ok(
    "commit C",
    js_commit(host_id, "/repo", "C", "T <t@e.com>", 1700000200),
  )
  let bases = js_exports_unwrap_ok(
    "mergeBase",
    js_merge_base(host_id, "/repo", "feature", "main"),
  )
  assert_eq(bases.length(), 1)
  assert_eq(bases[0], a)
  assert_true(
    js_exports_unwrap_ok(
      "isAncestor A->B",
      js_merge_base_is_ancestor(host_id, "/repo", a, b),
    ),
  )
  assert_false(
    js_exports_unwrap_ok(
      "isAncestor B->C",
      js_merge_base_is_ancestor(host_id, "/repo", b, c),
    ),
  )
  js_destroy_host(host_id)
}

///|
test "js exports: reflog reads HEAD log after commit" {
  let host_id = js_create_memory_host()
  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok("w", js_host_write_string(host_id, "/repo/a.txt", "a\n"))
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["a.txt"]))
  let cid = js_exports_unwrap_ok(
    "commit",
    js_commit(host_id, "/repo", "first", "Tester <t@example.com>", 1700000000),
  )
  let entries = js_exports_unwrap_ok(
    "reflog",
    js_reflog(host_id, "/repo", "HEAD"),
  )
  assert_true(entries.length() >= 1)
  let last = entries[entries.length() - 1]
  assert_eq(last.new_id, cid)
  assert_true(last.message.has_prefix("commit"))
  js_destroy_host(host_id)
}

///|
test "js exports: gc repacks reachable objects" {
  let host_id = js_create_memory_host()
  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok("w", js_host_write_string(host_id, "/repo/a.txt", "a\n"))
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["a.txt"]))
  let _ = js_exports_unwrap_ok(
    "commit",
    js_commit(host_id, "/repo", "first", "Tester <t@example.com>", 1700000000),
  )
  let result = js_exports_unwrap_ok("gc", js_gc(host_id, "/repo"))
  // one commit → commit + tree + blob are reachable and get packed
  assert_true(result.object_count >= 1)
  assert_eq(result.pack_id.length(), 40)
  js_destroy_host(host_id)
}

///|
test "js exports: fsck reports connectivity from refs" {
  let host_id = js_create_memory_host()
  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok("w", js_host_write_string(host_id, "/repo/a.txt", "a\n"))
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["a.txt"]))
  let _ = js_exports_unwrap_ok(
    "commit",
    js_commit(host_id, "/repo", "first", "Tester <t@example.com>", 1700000000),
  )
  let result = js_exports_unwrap_ok("fsck", js_fsck(host_id, "/repo"))
  assert_eq(result.errors, 0)
  assert_eq(result.missing.length(), 0)
  // commit + tree + blob reachable from HEAD
  assert_true(result.reachable >= 1)
  js_destroy_host(host_id)
}

///|
test "js exports: worktree list returns main worktree" {
  let host_id = js_create_memory_host()
  js_exports_unwrap_ok("init", js_git_init(host_id, "/repo", "main"))
  js_exports_unwrap_ok("w", js_host_write_string(host_id, "/repo/a.txt", "a\n"))
  js_exports_unwrap_ok("add", js_add_paths(host_id, "/repo", ["a.txt"]))
  let cid = js_exports_unwrap_ok(
    "commit",
    js_commit(host_id, "/repo", "first", "Tester <t@example.com>", 1700000000),
  )
  let worktrees = js_exports_unwrap_ok(
    "worktreeList",
    js_worktree_list(host_id, "/repo"),
  )
  assert_eq(worktrees.length(), 1)
  let main = worktrees[0]
  assert_true(main.is_main)
  assert_eq(main.branch, "main")
  assert_eq(main.head_id, cid)
  js_destroy_host(host_id)
}
