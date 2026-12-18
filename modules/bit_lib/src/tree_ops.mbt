///| Tree helpers for checkout/reset/merge

///|
pub struct TreeFileEntry {
  id : @bit.ObjectId
  mode : Int32
}

///|
fn worktree_is_case_insensitive(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  git_dir : String,
) -> Bool raise @bit.GitError {
  let lower_path = join_path(git_dir, "bit-case-probe-9fcb2c2d")
  let upper_path = join_path(git_dir, "BIT-CASE-PROBE-9FCB2C2D")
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
/// Whether `path` itself (not what it points to) is a symbolic link.
/// `is_file` / `is_dir` follow links, so a worktree symlink must be detected
/// with lstat before it is written over or removed. On targets without lstat
/// (JS, in-memory filesystems) there are no symlinks and this is false.
fn worktree_path_is_symlink(path : String) -> Bool {
  match @bitio.lstat_entry_meta(path) {
    Some(info) => info.kind is @bitio.WorktreeKindMeta::Symlink
    None => false
  }
}

///|
/// Remove a worktree path. A symlink is unlinked itself and never followed:
/// recursing through a link to a directory would delete the link target's
/// contents, which may lie outside the worktree.
fn remove_worktree_path_recursive(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  path : String,
) -> Unit raise @bit.GitError {
  if worktree_path_is_symlink(path) {
    fs.remove_file(path)
    return ()
  }
  if rfs.is_file(path) {
    fs.remove_file(path)
    return ()
  }
  if !rfs.is_dir(path) {
    return ()
  }
  let entries = rfs.readdir(path)
  for entry in entries {
    if entry == "." || entry == ".." {
      continue
    }
    remove_worktree_path_recursive(fs, rfs, join_path(path, entry))
  }
  fs.remove_dir(path)
}

///|
fn tree_ops_get_rel_path(from : String, to : String) -> String {
  let from_parts : Array[String] = from
    .split("/")
    .filter(s => s.to_owned().length() > 0)
    .map(s => s.to_owned())
    .collect()
  let to_parts : Array[String] = to
    .split("/")
    .filter(s => s.to_owned().length() > 0)
    .map(s => s.to_owned())
    .collect()
  let mut common = 0
  while common < from_parts.length() && common < to_parts.length() {
    if from_parts[common] == to_parts[common] {
      common += 1
    } else {
      break
    }
  }
  let mut result = ""
  for _ in 0..<(from_parts.length() - common) {
    result = result + "../"
  }
  for i in common..<to_parts.length() {
    if result.length() > 0 && !result.has_suffix("/") {
      result = result + "/"
    }
    result = result + to_parts[i]
  }
  result
}

///|
fn tree_ops_find_submodule_name_in_content(
  content : String,
  path : String,
) -> String? {
  let mut current_name : String? = None
  let mut current_path : String? = None
  for line_view in content.split("\n") {
    let line = line_view.to_owned()
    let trimmed = line.trim(chars=" \t").to_owned()
    if trimmed.has_prefix("[submodule \"") && trimmed.has_suffix("\"]") {
      match (current_name, current_path) {
        (Some(name), Some(current)) if current == path => return Some(name)
        _ => ()
      }
      let name = String::unsafe_substring(
        trimmed,
        start=12,
        end=trimmed.length() - 2,
      )
      current_name = Some(name)
      current_path = None
      continue
    }
    if trimmed.has_prefix("[") {
      match (current_name, current_path) {
        (Some(name), Some(current)) if current == path => return Some(name)
        _ => ()
      }
      current_name = None
      current_path = None
      continue
    }
    if current_name is Some(_) && trimmed.has_prefix("path = ") {
      current_path = Some(
        String::unsafe_substring(trimmed, start=7, end=trimmed.length()),
      )
    }
  }
  match (current_name, current_path) {
    (Some(name), Some(current)) if current == path => Some(name)
    _ => None
  }
}

///|
fn tree_ops_find_submodule_name_by_path(
  rfs : &@bit.RepoFileSystem,
  root : String,
  path : String,
  gitmodules_content~ : String? = None,
) -> String {
  match gitmodules_content {
    Some(content) =>
      tree_ops_find_submodule_name_in_content(content, path).unwrap_or(path)
    None => {
      let gitmodules_path = join_path(root, ".gitmodules")
      if !rfs.is_file(gitmodules_path) {
        return path
      }
      let content = decode_bytes_lossy(
        rfs.read_file(gitmodules_path) catch {
          _ => return path
        },
      )
      tree_ops_find_submodule_name_in_content(content, path).unwrap_or(path)
    }
  }
}

///|
fn tree_ops_set_core_config_value(
  content : String,
  key : String,
  value : String,
) -> String {
  let lines : Array[String] = []
  let mut in_core = false
  let mut found_section = false
  let mut key_set = false
  for line_view in content.split("\n") {
    let line = line_view.to_owned()
    let trimmed = line.trim(chars=" \t").to_owned()
    if trimmed == "[core]" {
      in_core = true
      found_section = true
      lines.push(line)
      continue
    }
    if in_core && trimmed.has_prefix("[") {
      if !key_set {
        lines.push("\t\{key} = \{value}")
        key_set = true
      }
      in_core = false
    }
    if in_core &&
      (
        trimmed == key ||
        trimmed.has_prefix(key + " =") ||
        trimmed.has_prefix(key + "=")
      ) {
      lines.push("\t\{key} = \{value}")
      key_set = true
      continue
    }
    lines.push(line)
  }
  if found_section {
    if in_core && !key_set {
      lines.push("\t\{key} = \{value}")
    }
  } else {
    if lines.length() > 0 &&
      lines[lines.length() - 1].trim(chars=" \t").length() > 0 {
      lines.push("")
    }
    lines.push("[core]")
    lines.push("\t\{key} = \{value}")
  }
  lines.join("\n")
}

///|
fn tree_ops_read_target_gitmodules_content(
  db : ObjectDb,
  rfs : &@bit.RepoFileSystem,
  files : Map[String, TreeFileEntry],
) -> String? {
  match files.get(".gitmodules") {
    Some(info) => {
      let obj = db.get(rfs, info.id) catch { _ => return None }
      match obj {
        Some(obj) if obj.obj_type == @bit.ObjectType::Blob =>
          Some(decode_bytes_lossy(obj.data))
        _ => None
      }
    }
    None => None
  }
}

///|
/// A submodule name is safe to use as `<git_dir>/modules/<name>` and as a
/// `[submodule "<name>"]` config subsection. Mirrors git's
/// `check_submodule_name` (non-empty, no `..` component with `/` or `\\`
/// as separator), and additionally rejects an absolute name and the
/// characters that would end the quoted config subsection or the line
/// (`"`, CR, LF, NUL).
pub fn is_valid_submodule_name(name : String) -> Bool {
  if name.length() == 0 || name.has_prefix("/") {
    return false
  }
  let mut seg_start = 0
  for i in 0..<=name.length() {
    let c = if i < name.length() { name.unsafe_get(i) } else { '/' }
    if c == '"' || c == '\n' || c == '\r' || c == 0 {
      return false
    }
    if c == '/' || c == '\\' {
      if i - seg_start == 2 &&
        name.unsafe_get(seg_start) == '.' &&
        name.unsafe_get(seg_start + 1) == '.' {
        return false
      }
      seg_start = i + 1
    }
  }
  true
}

///|
fn restore_gitlink_worktree(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  root : String,
  git_dir : String,
  path : String,
  commit_id : @bit.ObjectId,
  gitmodules_content~ : String? = None,
) -> Unit raise @bit.GitError {
  let full_path = join_path(root, path)
  let worktree_git_path = join_path(full_path, ".git")
  // A symlink left at the gitlink path (from an earlier commit) is replaced,
  // never followed: following it would create the submodule's `.git` and
  // checkout inside the link target.
  if worktree_path_is_symlink(full_path) || rfs.is_file(full_path) {
    fs.remove_file(full_path)
  }
  let has_existing_worktree = rfs.is_file(worktree_git_path) ||
    rfs.is_dir(worktree_git_path)
  let submodule_name = tree_ops_find_submodule_name_by_path(
    rfs,
    root,
    path,
    gitmodules_content~,
  )
  fs.mkdir_p(full_path)
  // The name comes from the checked-out `.gitmodules`; an unchecked
  // `../../x` would make a tracked directory the submodule's git dir.
  if !is_valid_submodule_name(submodule_name) {
    return ()
  }
  let modules_dir = join_path(join_path(git_dir, "modules"), submodule_name)
  if !rfs.is_dir(modules_dir) {
    return ()
  }
  let rel_path = tree_ops_get_rel_path(full_path, modules_dir)
  let config_path = join_path(modules_dir, "config")
  let config_content = if rfs.is_file(config_path) {
    decode_bytes_lossy(rfs.read_file(config_path))
  } else {
    ""
  }
  let with_worktree = tree_ops_set_core_config_value(
    config_content,
    "worktree",
    tree_ops_get_rel_path(modules_dir, full_path),
  )
  let with_bare = tree_ops_set_core_config_value(with_worktree, "bare", "false")
  fs.write_string(config_path, with_bare)
  if rfs.is_file(worktree_git_path) {
    fs.write_string(worktree_git_path, "gitdir: \{rel_path}\n")
  } else if !has_existing_worktree {
    fs.write_string(worktree_git_path, "gitdir: \{rel_path}\n")
  }
  if has_existing_worktree {
    return ()
  }
  fs.write_string(join_path(modules_dir, "HEAD"), commit_id.to_hex() + "\n")
  let db = ObjectDb::load_lazy(rfs, modules_dir)
  db.set_skip_verify(true)
  let files = collect_tree_files_from_commit(db, rfs, commit_id)
  let entries = write_worktree_and_build_index(
    db,
    fs,
    rfs,
    full_path,
    modules_dir,
    files,
    remove_missing=true,
  )
  write_index_entries(fs, modules_dir, entries)
}

///|
pub fn collect_tree_files(
  db : ObjectDb,
  fs : &@bit.RepoFileSystem,
  tree_id : @bit.ObjectId,
) -> Map[String, TreeFileEntry] raise @bit.GitError {
  let out : Map[String, TreeFileEntry] = Map([])
  collect_tree_files_inner(db, fs, tree_id, "", out)
  out
}

///|
pub fn collect_tree_files_from_commit(
  db : ObjectDb,
  fs : &@bit.RepoFileSystem,
  commit_id : @bit.ObjectId,
) -> Map[String, TreeFileEntry] raise @bit.GitError {
  let commit_obj = db.get(fs, commit_id)
  match commit_obj {
    None => raise @bit.GitError::InvalidObject("Missing commit object")
    Some(obj) => {
      if obj.obj_type != @bit.ObjectType::Commit {
        raise @bit.GitError::InvalidObject("Object is not a commit")
      }
      let info = @bit.parse_commit(obj.data)
      collect_tree_files(db, fs, info.tree)
    }
  }
}

///|
pub fn tree_files_to_index(
  db : ObjectDb,
  fs : &@bit.RepoFileSystem,
  files : Map[String, TreeFileEntry],
) -> Array[IndexEntry] raise @bit.GitError {
  let entries : Array[IndexEntry] = []
  for path, info in files {
    if is_gitlink_mode_int(info.mode) {
      entries.push({
        path,
        id: info.id,
        mode: info.mode,
        size: 0,
        mtime_sec: 0,
        mtime_nsec: 0,
        intent_to_add: false,
        dev: 0,
        ino: 0,
        uid: 0,
        gid: 0,
      })
      continue
    }
    let obj = db.get(fs, info.id)
    match obj {
      None =>
        raise @bit.GitError::InvalidObject(
          "Missing blob object: " + info.id.to_hex(),
        )
      Some(o) => {
        if o.obj_type != @bit.ObjectType::Blob {
          raise @bit.GitError::InvalidObject("Object is not a blob")
        }
        entries.push({
          path,
          id: info.id,
          mode: info.mode,
          size: o.data.length(),
          mtime_sec: 0,
          mtime_nsec: 0,
          intent_to_add: false,
          dev: 0,
          ino: 0,
          uid: 0,
          gid: 0,
        })
      }
    }
  }
  entries.sort_by((a, b) => index_path_compare_git_order(a.path, b.path))
  entries
}

///|
fn tree_ops_remove_missing_paths(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  root : String,
  git_dir : String,
  files : Map[String, TreeFileEntry],
  preserve_removed_gitlinks : Bool,
) -> Unit raise @bit.GitError {
  let entries = read_index_entries(rfs, git_dir)
  let emptied_candidates : Array[String] = []
  for entry in entries {
    if files.contains(entry.path) {
      continue
    }
    let path = join_path(root, entry.path)
    // lstat: a symlink (even dangling or self-referencing) is removed.
    if worktree_path_is_symlink(path) || rfs.is_file(path) {
      fs.remove_file(path)
      emptied_candidates.push(parent_dir(path))
    } else if !rfs.is_dir(path) {
      // Already gone: git still prunes the directories it leaves empty.
      emptied_candidates.push(parent_dir(path))
    } else if is_gitlink_mode_int(entry.mode) && rfs.is_dir(path) {
      let bit_marker = join_path(path, ".git")
      if preserve_removed_gitlinks &&
        (rfs.is_file(bit_marker) || rfs.is_dir(bit_marker)) {
        continue
      }
      remove_worktree_path_recursive(fs, rfs, path)
    }
  }
  tree_ops_prune_empty_dirs(fs, rfs, root, emptied_candidates)
}

///|
/// Remove directories left empty by tree_ops_remove_missing_paths, walking
/// upward from each candidate until a non-empty directory or `root` is
/// reached. Best-effort: any I/O error just stops pruning that branch
/// rather than failing the checkout that triggered it.
fn tree_ops_prune_empty_dirs(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  root : String,
  candidate_dirs : Array[String],
) -> Unit {
  let normalized_root = normalize_path(root)
  let visited : Map[String, Bool] = Map([])
  for start_dir in candidate_dirs {
    let mut dir = start_dir
    while dir.length() > 0 &&
          normalize_path(dir) != normalized_root &&
          !visited.contains(dir) {
      visited[dir] = true
      if !rfs.is_dir(dir) {
        break
      }
      let children = rfs.readdir(dir) catch { _ => [""] }
      if children.length() > 0 {
        break
      }
      fs.remove_dir(dir) catch {
        _ => break
      }
      dir = parent_dir(dir)
    }
  }
}

///|
fn tree_ops_prepare_blob_path(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  full_path : String,
  path : String,
) -> Unit raise @bit.GitError {
  // A symlink left at this path by an earlier checkout must be replaced, not
  // written through: opening it for writing would follow the link and
  // overwrite whatever it points to (`.git/config`, a file outside the
  // worktree, ...). Unlink it so the blob is written as a fresh file.
  if worktree_path_is_symlink(full_path) {
    fs.remove_file(full_path)
    return
  }
  if !rfs.is_dir(full_path) {
    return
  }
  let bit_marker = join_path(full_path, ".git")
  if rfs.is_file(bit_marker) || rfs.is_dir(bit_marker) {
    raise @bit.GitError::InvalidObject(
      "Refusing to overwrite submodule: \{path}",
    )
  }
  remove_worktree_path_recursive(fs, rfs, full_path)
}

///|
/// Check that `rel_path` is safe to touch below `root`: each component is a
/// valid tree entry name (no `.git`, `..`, empty or `/`-containing parts) and
/// no parent directory on disk is a symlink.
pub fn verify_worktree_path(
  root : String,
  rel_path : String,
) -> Unit raise @bit.GitError {
  for component in rel_path.split("/") {
    @bit.verify_tree_entry_name(component.to_owned())
  }
  verify_no_symlink_in_parents(root, rel_path)
}

///|
/// Like `verify_worktree_path`, and additionally refuse when `rel_path`
/// itself is a symlink: for a directory the caller is about to populate
/// (a submodule worktree), following it would write outside the worktree.
pub fn verify_worktree_dir_path(
  root : String,
  rel_path : String,
) -> Unit raise @bit.GitError {
  verify_worktree_path(root, rel_path)
  if worktree_path_is_symlink(join_path(root, rel_path)) {
    raise @bit.GitError::InvalidObject("'\{rel_path}' is a symbolic link")
  }
}

///|
/// Write `data` to the worktree file at `rel_path` (relative to `root`) the
/// way checkout does: every path component must be a valid tree entry name
/// (no `.git`, `..`, empty or `/`-containing components), no parent
/// directory on disk may be a symlink, and a symlink or directory already at
/// the path is replaced rather than written through. For commands that
/// write worktree files outside the checkout machinery (revert, subdir
/// merge), so tree content cannot redirect the write into `.git` or outside
/// the worktree.
pub fn write_worktree_file_safely(
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  root : String,
  rel_path : String,
  data : Bytes,
) -> Unit raise @bit.GitError {
  verify_worktree_path(root, rel_path)
  let full_path = join_path(root, rel_path)
  tree_ops_prepare_blob_path(fs, rfs, full_path, rel_path)
  fs.mkdir_p(parent_dir(full_path))
  fs.write_file(full_path, data)
}

///|
/// Refuse to write a blob if any of its parent components on disk is
/// a symlink. Defense against the "leave a symlink behind on one
/// checkout, then write through it on the next" attack — bit creates
/// symlinks in `apply_worktree_modes`, and a follow-up checkout of a
/// different tree could otherwise write through the lingering link.
///
/// Uses `@bitio.lstat_entry_meta` so it doesn't follow symlinks. On
/// JS / non-native targets (where lstat is unavailable) the check is
/// a no-op — which is acceptable because there are no symlinks in
/// the in-memory `TestFs` either: `fs.write_file(linkpath, target)`
/// writes a regular file.
fn verify_no_symlink_in_parents(
  root : String,
  rel_path : String,
) -> Unit raise @bit.GitError {
  // Walk every ancestor of `rel_path` (excluding the leaf and root
  // itself) and lstat each. Worktree root is trusted.
  let n = rel_path.length()
  for i in 0..<n {
    if rel_path.unsafe_get(i) != '/' {
      continue
    }
    let component = String::unsafe_substring(rel_path, start=0, end=i)
    let abs = join_path(root, component)
    match @bitio.lstat_entry_meta(abs) {
      Some(info) =>
        if info.kind is @bitio.WorktreeKindMeta::Symlink {
          raise @bit.GitError::InvalidObject(
            "Refusing to write through symlink in path: \{component}",
          )
        }
      None => () // No native lstat or path doesn't exist yet — OK.
    }
  }
}

///|
pub fn write_worktree_from_files(
  db : ObjectDb,
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  root : String,
  git_dir : String,
  files : Map[String, TreeFileEntry],
  remove_missing~ : Bool = false,
  preserve_removed_gitlinks~ : Bool = false,
) -> Unit raise @bit.GitError {
  if remove_missing {
    tree_ops_remove_missing_paths(
      fs, rfs, root, git_dir, files, preserve_removed_gitlinks,
    )
  }
  let autocrlf = read_autocrlf_setting(rfs, git_dir)
  let core_eol = read_core_eol_setting(rfs, git_dir)
  let items = files.to_array()
  items.sort_by((left, right) => {
    let (left_path, _) = left
    let (right_path, _) = right
    String::compare(left_path, right_path)
  })
  let gitmodules_content = tree_ops_read_target_gitmodules_content(
    db, rfs, files,
  )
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
    let skip_write = skip_paths.contains(path)
    if skip_write {
      continue
    }
    if is_gitlink_mode_int(info.mode) {
      restore_gitlink_worktree(
        fs,
        rfs,
        root,
        git_dir,
        path,
        info.id,
        gitmodules_content~,
      )
      continue
    }
    verify_no_symlink_in_parents(root, path)
    let full_path = join_path(root, path)
    tree_ops_prepare_blob_path(fs, rfs, full_path, path)
    let obj = db.get(rfs, info.id)
    match obj {
      None =>
        raise @bit.GitError::InvalidObject(
          "Missing blob object: " + info.id.to_hex(),
        )
      Some(o) => {
        if o.obj_type != @bit.ObjectType::Blob {
          raise @bit.GitError::InvalidObject("Object is not a blob")
        }
        let full_path = join_path(root, path)
        let dir = parent_dir(full_path)
        fs.mkdir_p(dir)
        let attrs = resolve_eol_attrs(rfs, root, path)
        let data = if attrs.filter == Some("lfs") && is_lfs_pointer(o.data) {
          match parse_lfs_pointer(o.data) {
            Some(ptr) =>
              match lfs_get_cached_content(rfs, git_dir, ptr.oid) {
                Some(cached) => cached
                None => o.data
              }
            None => o.data
          }
        } else {
          o.data
        }
        let output = smudge_for_checkout(data, attrs, autocrlf, core_eol~)
        fs.write_file(full_path, output)
        tree_ops_apply_entry_mode(fs, full_path, info.mode, o.data)
      }
    }
  }
}

///|
/// Combined worktree write + index build — reads each blob only once.
pub fn write_worktree_and_build_index(
  db : ObjectDb,
  fs : &@bit.FileSystem,
  rfs : &@bit.RepoFileSystem,
  root : String,
  git_dir : String,
  files : Map[String, TreeFileEntry],
  remove_missing~ : Bool = false,
  preserve_removed_gitlinks~ : Bool = false,
) -> Array[IndexEntry] raise @bit.GitError {
  if remove_missing {
    tree_ops_remove_missing_paths(
      fs, rfs, root, git_dir, files, preserve_removed_gitlinks,
    )
  }
  let autocrlf = read_autocrlf_setting(rfs, git_dir)
  let core_eol = read_core_eol_setting(rfs, git_dir)
  let items = files.to_array()
  items.sort_by((left, right) => {
    let (left_path, _) = left
    let (right_path, _) = right
    String::compare(left_path, right_path)
  })
  let gitmodules_content = tree_ops_read_target_gitmodules_content(
    db, rfs, files,
  )
  let paths : Array[String] = []
  for item in items {
    let (path, _) = item
    paths.push(path)
  }
  let skip_paths = detect_case_insensitive_collision_skips(
    fs, rfs, git_dir, paths,
  )
  let index_entries : Array[IndexEntry] = []
  for item in items {
    let (path, info) = item
    let skip_write = skip_paths.contains(path)
    if is_gitlink_mode_int(info.mode) {
      if !skip_write {
        restore_gitlink_worktree(
          fs,
          rfs,
          root,
          git_dir,
          path,
          info.id,
          gitmodules_content~,
        )
      }
      index_entries.push({
        path,
        id: info.id,
        mode: info.mode,
        size: 0,
        mtime_sec: 0,
        mtime_nsec: 0,
        intent_to_add: false,
        dev: 0,
        ino: 0,
        uid: 0,
        gid: 0,
      })
      continue
    }
    if !skip_write {
      verify_no_symlink_in_parents(root, path)
      let full_path = join_path(root, path)
      tree_ops_prepare_blob_path(fs, rfs, full_path, path)
    }
    let obj = db.get(rfs, info.id)
    match obj {
      None =>
        raise @bit.GitError::InvalidObject(
          "Missing blob object: " + info.id.to_hex(),
        )
      Some(o) => {
        if o.obj_type != @bit.ObjectType::Blob {
          raise @bit.GitError::InvalidObject("Object is not a blob")
        }
        let full_path = join_path(root, path)
        if !skip_write {
          let dir = parent_dir(full_path)
          fs.mkdir_p(dir)
          let attrs = resolve_eol_attrs(rfs, root, path)
          let data = if attrs.filter == Some("lfs") && is_lfs_pointer(o.data) {
            match parse_lfs_pointer(o.data) {
              Some(ptr) =>
                match lfs_get_cached_content(rfs, git_dir, ptr.oid) {
                  Some(cached) => cached
                  None => o.data
                }
              None => o.data
            }
          } else {
            o.data
          }
          let output = smudge_for_checkout(data, attrs, autocrlf, core_eol~)
          fs.write_file(full_path, output)
          tree_ops_apply_entry_mode(fs, full_path, info.mode, o.data)
        }
        // Get actual mtime from the file we just wrote
        let (mtime_sec, mtime_nsec) = match
          @bitio.worktree_entry_meta_sync(rfs, full_path) {
          Some(meta) => meta.mtime()
          None => (0, 0)
        }
        index_entries.push({
          path,
          id: info.id,
          mode: info.mode,
          size: o.data.length(),
          mtime_sec,
          mtime_nsec,
          intent_to_add: false,
          dev: 0,
          ino: 0,
          uid: 0,
          gid: 0,
        })
      }
    }
  }
  index_entries
}

///|
fn collect_tree_files_inner(
  db : ObjectDb,
  fs : &@bit.RepoFileSystem,
  tree_id : @bit.ObjectId,
  prefix : String,
  out : Map[String, TreeFileEntry],
) -> Unit raise @bit.GitError {
  let tree_obj = db.get(fs, tree_id)
  match tree_obj {
    None =>
      raise @bit.GitError::InvalidObject(
        "Missing tree object: " + tree_id.to_hex(),
      )
    Some(obj) => {
      if obj.obj_type != @bit.ObjectType::Tree {
        raise @bit.GitError::InvalidObject("Object is not a tree")
      }
      let entries = @bit.parse_tree(obj.data)
      for entry in entries {
        // Reject names that would let a malicious tree write outside
        // the worktree or into .git. Done here (the bytes→path
        // boundary) so parsing legacy bytes still succeeds.
        @bit.verify_tree_entry_name(entry.name, mode=entry.mode)
        let path = if prefix.length() == 0 {
          entry.name
        } else {
          prefix + "/" + entry.name
        }
        if is_tree_mode(entry.mode) {
          collect_tree_files_inner(db, fs, entry.id, path, out)
        } else {
          let mode = worktree_parse_octal(entry.mode)
          out[path] = { id: entry.id, mode, }
        }
      }
    }
  }
}

///|
/// After writing a blob: make a symlink entry a real symlink and give a
/// regular file its 644/755 mode, where the platform supports it (native);
/// otherwise the plain file just written stays.
fn tree_ops_apply_entry_mode(
  fs : &@bit.FileSystem,
  full_path : String,
  mode : Int32,
  data : Bytes,
) -> Unit {
  if mode == 0o120000 {
    let target = @utf8.decode_lossy(data[:])
    let removed = try {
      fs.remove_file(full_path)
      true
    } catch {
      _ => false
    }
    if removed && !@bitio.worktree_make_symlink(target, full_path) {
      // Unsupported: put the plain file back.
      fs.write_file(full_path, data) catch {
        _ => ()
      }
    }
  } else if mode == 0o100755 {
    ignore(@bitio.worktree_set_mode(full_path, 0o755))
  } else if mode == 0o100644 {
    ignore(@bitio.worktree_set_mode(full_path, 0o644))
  }
}
