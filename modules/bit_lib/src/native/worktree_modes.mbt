///| Worktree mode normalization (symlink/executable)

///|
pub async fn apply_worktree_modes_from_commit(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  root : String,
  git_dir : String,
  commit_id : @bit.ObjectId,
) -> Unit raise @bit.GitError {
  let db = @bitlib.ObjectDb::load(rfs, git_dir)
  let files = @bitlib.collect_tree_files_from_commit(db, rfs, commit_id)
  apply_worktree_modes_from_files(db, rfs, fs, root, git_dir, files)
}

///|
async fn apply_worktree_modes_from_files(
  db : @bitlib.ObjectDb,
  rfs : &@bit.RepoFileSystem,
  fs : &@bit.FileSystem,
  root : String,
  git_dir : String,
  files : Map[String, @bitlib.TreeFileEntry],
) -> Unit raise @bit.GitError {
  let items = files.to_array()
  items.sort_by((left, right) => {
    let (left_path, _) = left
    let (right_path, _) = right
    String::compare(left_path, right_path)
  })
  let paths : Array[String] = []
  for item in items {
    let (path, _) = item
    paths.push(path)
  }
  let skip_paths = detect_case_insensitive_collision_skips(
    fs, rfs, git_dir, paths,
  )
  for item in items {
    let (path, info) = item
    if skip_paths.contains(path) {
      continue
    }
    let full_path = worktree_modes_join_path(root, path)
    if is_gitlink_mode_int(info.mode) {
      fs.mkdir_p(full_path)
      continue
    }
    if is_symlink_mode_int(info.mode) {
      let target = read_symlink_target(db, rfs, info.id)
      apply_symlink(full_path, target)
      continue
    }
    if is_regular_file_mode_int(info.mode) {
      if is_executable_mode_int(info.mode) {
        apply_file_mode(full_path, 0o755)
      } else {
        apply_file_mode(full_path, 0o644)
      }
    }
  }
}

///|
fn read_symlink_target(
  db : @bitlib.ObjectDb,
  rfs : &@bit.RepoFileSystem,
  id : @bit.ObjectId,
) -> String raise @bit.GitError {
  let obj = db.get(rfs, id)
  match obj {
    None => raise @bit.GitError::InvalidObject("Missing blob object")
    Some(o) => {
      if o.obj_type != @bit.ObjectType::Blob {
        raise @bit.GitError::InvalidObject("Object is not a blob")
      }
      @utf8.decode_lossy(o.data[:])
    }
  }
}

///|
fn worktree_is_case_insensitive(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  git_dir : String,
) -> Bool raise @bit.GitError {
  let lower_path = if git_dir.has_suffix("/") {
    git_dir + "bit-case-probe-9fcb2c2d"
  } else {
    git_dir + "/bit-case-probe-9fcb2c2d"
  }
  let upper_path = if git_dir.has_suffix("/") {
    git_dir + "BIT-CASE-PROBE-9FCB2C2D"
  } else {
    git_dir + "/BIT-CASE-PROBE-9FCB2C2D"
  }
  if rfs.is_file(lower_path) ||
    rfs.is_dir(lower_path) ||
    rfs.is_file(upper_path) ||
    rfs.is_dir(upper_path) {
    return false
  }
  fs.write_string(lower_path, "1")
  let insensitive = rfs.is_file(upper_path)
  if rfs.is_file(lower_path) {
    fs.remove_file(lower_path)
  }
  insensitive
}

///|
fn detect_case_insensitive_collision_skips(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  git_dir : String,
  paths : Array[String],
) -> Map[String, Bool] raise @bit.GitError {
  let skip : Map[String, Bool] = Map([])
  if !worktree_is_case_insensitive(fs, rfs, git_dir) {
    return skip
  }
  let mut i = 0
  while i < paths.length() {
    let left = paths[i]
    let left_fold = left.to_lower()
    let mut j = i + 1
    while j < paths.length() {
      let right = paths[j]
      let right_fold = right.to_lower()
      if left_fold == right_fold {
        skip[right] = true
      } else {
        let right_prefix = right_fold + "/"
        let left_prefix = left_fold + "/"
        if left_fold.has_prefix(right_prefix) {
          skip[right] = true
        } else if right_fold.has_prefix(left_prefix) {
          skip[left] = true
        }
      }
      j += 1
    }
    i += 1
  }
  skip
}

///|
async fn apply_symlink(
  path : String,
  target : String,
) -> Unit raise @bit.GitError {
  // Already the right link (e.g. the tree writer created it): keep it.
  if @bitio.read_symlink_target_path(path) is Some(existing) &&
    existing == target {
    return
  }
  remove_path_if_exists(path)
  @afs.symlink(target~, path) catch {
    err => raise @bit.GitError::IoError(err.to_string())
  }
}

///|
async fn apply_file_mode(
  path : String,
  mode : Int32,
) -> Unit raise @bit.GitError {
  // chmod follows symlinks: never change the mode of whatever a worktree
  // symlink points to.
  let is_symlink = try (
    @afs.kind(path, follow_symlink=false) is @afs.FileKind::SymLink
  ) catch {
    _ => false
  }
  if is_symlink {
    return
  }
  @afs.chmod(path, mode) catch {
    err => raise @bit.GitError::IoError(err.to_string())
  }
}

///|
async fn remove_path_if_exists(path : String) -> Unit raise @bit.GitError {
  // lstat-based: a dangling symlink exists too and must be removed.
  let exists = try {
    ignore(@afs.kind(path, follow_symlink=false))
    true
  } catch {
    _ => false
  }
  if !exists {
    return
  }
  let is_dir = try (
    @afs.kind(path, follow_symlink=false) is @afs.FileKind::Directory
  ) catch {
    _ => false
  }
  if is_dir {
    @afs.rmdir(path, recursive=true) catch {
      err => raise @bit.GitError::IoError(err.to_string())
    }
  } else {
    @afs.remove(path) catch {
      err => raise @bit.GitError::IoError(err.to_string())
    }
  }
}

///|

///|
fn is_executable_mode_int(mode : Int32) -> Bool {
  mode == 0o100755
}

///|
fn is_symlink_mode_int(mode : Int32) -> Bool {
  mode == 0o120000
}

///|
fn is_regular_file_mode_int(mode : Int32) -> Bool {
  mode == 0o100644 || mode == 0o100755
}

///|
fn is_gitlink_mode_int(mode : Int32) -> Bool {
  mode == 0o160000
}

///|
fn worktree_modes_join_path(root : String, path : String) -> String {
  if root.has_suffix("/") {
    root + path
  } else {
    root + "/" + path
  }
}

///|
/// Like `apply_worktree_modes_from_commit`, restricted to `paths` (the ones
/// a checkout actually wrote): files it left alone keep their local mode,
/// and a symlink the user deleted is not recreated.
pub async fn apply_worktree_modes_for_paths(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  root : String,
  git_dir : String,
  commit_id : @bit.ObjectId,
  paths : Array[String],
) -> Unit raise @bit.GitError {
  if paths.length() == 0 {
    return
  }
  let db = @bitlib.ObjectDb::load(rfs, git_dir)
  let all = @bitlib.collect_tree_files_from_commit(db, rfs, commit_id)
  let files : Map[String, @bitlib.TreeFileEntry] = Map([])
  for p in paths {
    match all.get(p) {
      Some(e) => files[p] = e
      None => ()
    }
  }
  apply_worktree_modes_from_files(db, rfs, fs, root, git_dir, files)
}

///|
/// Apply modes and symlinks for exactly `files` (path -> blob and mode),
/// e.g. the entries `restore_paths` just wrote from the index.
pub async fn apply_worktree_modes_for_files(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  root : String,
  git_dir : String,
  files : Map[String, @bitlib.TreeFileEntry],
) -> Unit raise @bit.GitError {
  if files.length() == 0 {
    return
  }
  let db = @bitlib.ObjectDb::load(rfs, git_dir)
  apply_worktree_modes_from_files(db, rfs, fs, root, git_dir, files)
}

///|
/// Apply modes and symlinks for `paths` as the index records them.
pub async fn apply_worktree_modes_for_index_paths(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  root : String,
  git_dir : String,
  paths : Array[String],
) -> Unit raise @bit.GitError {
  if paths.length() == 0 {
    return
  }
  let wanted : Map[String, Bool] = Map([])
  for p in paths {
    wanted[p] = true
  }
  let index_files = @bitlib.read_index_tree_files(rfs, git_dir)
  let files : Map[String, @bitlib.TreeFileEntry] = Map([])
  for path, entry in index_files {
    if wanted.contains(path) {
      files[path] = entry
    }
  }
  let common = @bitlib.resolve_common_git_dir(rfs, git_dir)
  apply_worktree_modes_for_files(fs, rfs, root, common, files)
}
