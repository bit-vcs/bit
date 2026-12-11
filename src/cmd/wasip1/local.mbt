// SPDX-License-Identifier: Apache-2.0
// Copyright (C) 2026 bit contributors

///|
fn local_repo(
  cwd : String,
  url : String,
  env : Map[String, String],
) -> Repo raise {
  let fs = WasiFs(())
  let path = match @git.resolve_local_repo_path(fs, cwd, url) {
    Some(path) => path
    None => raise Usage("expected a local repository path: " + url)
  }
  match repo_at(path, env, path) {
    Some(repo) => repo
    None => raise Usage("not a Git repository: " + path)
  }
}

///|
fn named_remote(repo : Repo, name : String) -> Repo raise {
  let url = match @git.get_remote_url(repo.fs, repo.common_dir, name) {
    Some(url) => url
    None => raise Usage("unknown remote: " + name)
  }
  local_repo(repo.root, url, repo.env)
}

///|
fn branch_ref(name : String) -> String raise {
  let refname = "refs/heads/" + name
  @object.ensure_valid_remote_refname(refname)
  refname
}

///|
fn current_branch(repo : Repo) -> String raise {
  match @git.read_head_ref(repo.fs, repo.git_dir) {
    Branch(name) => name
    Detached(_) => raise Usage("HEAD is detached; specify a branch")
  }
}

///|
fn write_local_ref(
  repo : Repo,
  name : String,
  id : @object.ObjectId,
  expected~ : () -> Unit raise = () => (),
) -> Unit raise {
  @object.ensure_valid_remote_refname(name)
  let path = @repo.join_path(repo.common_dir, name)
  @types.FileSystem::mkdir_p(repo.fs, @repo.parent_dir(path))
  write_locked(path, () => {
    expected()
    @utf8.encode(id.to_hex() + "\n")
  })
}

///|
fn transfer_commits(
  source : Repo,
  dest : Repo,
  heads : Array[@object.ObjectId],
) -> Unit raise {
  if @git.repo_hash_algorithm(source.fs, source.common_dir) !=
    @object.HashAlgorithm::Sha1 ||
    @git.repo_hash_algorithm(dest.fs, dest.common_dir) !=
    @object.HashAlgorithm::Sha1 {
    fail("local transport requires repositories using SHA-1")
  }
  if @types.RepoFileSystem::is_file(
      source.fs,
      @repo.join_path(source.common_dir, "shallow"),
    ) {
    fail("local transport requires a repository with complete history")
  }
  if heads.length() == 0 {
    return
  }
  let source_db = @git.ObjectDb::load(source.fs, source.common_dir)
  let dest_db = @git.ObjectDb::load(dest.fs, dest.common_dir)
  let objects = @git.collect_reachable_objects_from_commits(
    source_db,
    source.fs,
    heads,
  )
  let missing = objects.filter(obj => dest_db.get(dest.fs, obj.id) is None)
  if missing.length() > 0 {
    let pack = @pack.create_packfile(missing)
    let id = @object.ObjectId::from_bytes_at(pack, pack.length() - 20)
    let dir = @repo.join_path(dest.common_dir, "objects/pack")
    @types.FileSystem::mkdir_p(dest.fs, dir)
    let base = @repo.join_path(dir, "pack-" + id.to_hex())
    let index = @pack.build_pack_index(pack)
    if !@types.RepoFileSystem::is_file(dest.fs, base + ".pack") {
      write_locked(base + ".pack", () => pack)
    }
    if !@types.RepoFileSystem::is_file(dest.fs, base + ".idx") {
      write_locked(base + ".idx", () => index)
    }
  }
}

///|
fn fetch_local(repo : Repo, name : String) -> Unit raise {
  let remote = named_remote(repo, name)
  let (_, branches) = @git.list_branches(remote.fs, remote.common_dir)
  transfer_commits(remote, repo, branches.map(branch => branch.id))
  for branch in branches {
    write_local_ref(repo, "refs/remotes/" + name + "/" + branch.name, branch.id)
  }
}

///|
fn push_local(repo : Repo, name : String, branch : String) -> Unit raise {
  let remote = named_remote(repo, name)
  if !remote.bare {
    fail("the local push destination must be a bare repository")
  }
  if file_config(
      @repo.join_path(remote.common_dir, "config"),
      "extensions.refstorage",
    ) ==
    Some("reftable") {
    fail("local push requires a destination with loose or packed refs")
  }
  let refname = branch_ref(branch)
  let id = object_id(repo, refname)
  let old = @git.resolve_ref(remote.fs, remote.common_dir, refname)
  if old == Some(id) {
    return
  }
  if old is Some(old) {
    let db = @git.ObjectDb::load(repo.fs, repo.common_dir)
    guard db.get(repo.fs, old) is Some(_) &&
      @git.merge_base_is_ancestor(db, repo.fs, old, id) else {
      raise Usage("non-fast-forward push: fetch and merge first")
    }
  }
  transfer_commits(repo, remote, [id])
  write_local_ref(remote, refname, id, expected=() => {
    if @git.resolve_ref(remote.fs, remote.common_dir, refname) != old {
      fail("the destination ref changed; retry the push")
    }
  })
  write_local_ref(repo, "refs/remotes/" + name + "/" + branch, id)
}

///|
fn pull_local(repo : Repo, name : String, branch : String) -> Unit raise {
  fetch_local(repo, name)
  let upstream = "refs/remotes/" + name + "/" + branch
  let id = object_id(repo, upstream)
  let before = @git.resolve_head_commit(repo.fs, repo.git_dir)
  if before is Some(before) {
    let db = @git.ObjectDb::load(repo.fs, repo.common_dir)
    if @git.merge_base_is_ancestor(db, repo.fs, id, before) {
      line("Already up to date.")
      return
    }
    if !@git.merge_base_is_ancestor(db, repo.fs, before, id) {
      fail("branch has diverged; merge explicitly")
    }
  }
  merge_revision(repo, upstream, fast_forward_only=true)
}

///|
fn clone_local(
  cwd : String,
  env : Map[String, String],
  args : ArrayView[String],
) -> Unit raise {
  let url = match args {
    [url] | [url, _] if !url.has_prefix("-") => url
    _ => raise Usage("usage: clone LOCAL_PATH [DIR]")
  }
  let source = local_repo(cwd, url, env)
  let fs = source.fs
  let path = match args {
    [_, dest] => absolute(cwd, dest)
    _ => {
      let name = match source.root.rev_find("/") {
        Some(i) => source.root[i + 1:].to_owned()
        None => source.root
      }
      let name = name.strip_suffix(".git").unwrap_or(name[:]).to_owned()
      if name == "" {
        raise Usage("specify a destination directory")
      }
      absolute(cwd, name)
    }
  }
  if @types.RepoFileSystem::is_dir(fs, path) {
    if @types.RepoFileSystem::readdir(fs, path).length() != 0 {
      fail("clone destination is not empty: " + path)
    }
  } else if @types.RepoFileSystem::is_file(fs, path) {
    fail("clone destination already exists: " + path)
  }
  let head = @git.read_head_ref(fs, source.git_dir)
  let branch = match head {
    Branch(branch) => branch
    Detached(_) => "main"
  }
  branch_ref(branch) |> ignore
  let (_, branches) = @git.list_branches(fs, source.common_dir)
  let ids = branches.map(branch => branch.id)
  if head is Detached(id) {
    ids.push(id)
  }
  let random = FixedArray::make(20, b'\x00')
  @wasi.random_get(random)
  let suffix = @object.ObjectId::from_bytes_at(Bytes::from_array(random[:]), 0).to_hex()
  let stage = path + ".bit-clone-" + suffix
  @types.FileSystem::mkdir_p(fs, @repo.parent_dir(path))
  @fs.mkdir(stage[:])
  let mut renamed = false
  defer (if !renamed { remove_created_tree(stage) catch { _ => () } })
  @git.init_repo(fs, stage, default_branch=branch)
  let dest = match repo_at(stage, env, stage) {
    Some(dest) => dest
    None => raise Usage("could not initialize clone")
  }
  set_config(dest.common_dir, "core.filemode", "false")
  transfer_commits(source, dest, ids)
  add_remote(dest, "origin", source.root)
  for entry in branches {
    write_local_ref(dest, "refs/remotes/origin/" + entry.name, entry.id)
  }
  match head {
    Branch(branch) => {
      if @git.resolve_ref(source.fs, source.common_dir, branch_ref(branch))
        is Some(id) {
        write_local_ref(dest, branch_ref(branch), id)
        @git.checkout(fs, fs, stage, branch) |> ignore
      }
      @git.set_config_key(
        fs,
        fs,
        dest.common_dir,
        "branch",
        branch,
        "remote",
        "origin",
      )
      @git.set_config_key(
        fs,
        fs,
        dest.common_dir,
        "branch",
        branch,
        "merge",
        branch_ref(branch),
      )
    }
    Detached(id) =>
      @git.checkout(fs, fs, stage, id.to_hex(), detach=true) |> ignore
  }
  rename_path(stage, path)
  renamed = true
  line("Cloned into " + path)
}
