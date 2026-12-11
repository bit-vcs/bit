// SPDX-License-Identifier: Apache-2.0
// Copyright (C) 2026 bit contributors

///|
priv struct WasiFs(Unit)

///|
fn io_error(path : String, error : Error) -> @object.GitError {
  @object.GitError::IoError(path + ": " + @debug.to_string(error))
}

///|
fn read_bytes(path : String) -> Bytes raise {
  let file = @fs.open(path[:], mode=ReadOnly)
  defer file.close()
  let size = file.size()
  guard size >= 0L && size <= 0x7fffffffL else { raise @wasi.Errno::Fbig }
  let buffer = FixedArray::make(size.to_int(), b'\x00')
  let mut offset = 0
  while offset < buffer.length() {
    let count = @sync_io.Reader::read_sync(
      file,
      buffer,
      offset~,
      max_len=@cmp.minimum(1 << 20, buffer.length() - offset),
    )
    if count == 0 {
      raise @sync_io.ReaderClosed
    }
    offset += count
  }
  buffer.unsafe_reinterpret_as_bytes()
}

///|
fn mkdir_p(path : String) -> Unit raise {
  if path == "" || path == "." || path == "/" {
    return
  }
  @fs.mkdir(path[:]) catch {
    @wasi.Errno::Noent => {
      mkdir_p(@repo.parent_dir(path))
      @fs.mkdir(path[:]) catch {
        @wasi.Errno::Exist if @fs.kind(path[:]) is Directory => ()
        err => raise err
      }
    }
    @wasi.Errno::Exist if @fs.kind(path[:]) is Directory => ()
    err => raise err
  }
}

///|
impl @types.FileSystem for WasiFs with fn mkdir_p(_, path) {
  mkdir_p(path) catch {
    err => raise io_error(path, err)
  }
}

///|
impl @types.FileSystem for WasiFs with fn write_file(_, path, content) {
  @fs.write_file_sync(path[:], content, create=true, truncate=true) catch {
    err => raise io_error(path, err)
  }
}

///|
impl @types.FileSystem for WasiFs with fn write_string(self, path, content) {
  @types.FileSystem::write_file(self, path, @utf8.encode(content))
}

///|
impl @types.FileSystem for WasiFs with fn remove_file(_, path) {
  @fs.remove(path[:]) catch {
    err => raise io_error(path, err)
  }
}

///|
impl @types.FileSystem for WasiFs with fn remove_dir(_, path) {
  @fs.rmdir(path[:]) catch {
    err => raise io_error(path, err)
  }
}

///|
impl @types.RepoFileSystem for WasiFs with fn read_file(_, path) {
  read_bytes(path) catch {
    err => raise io_error(path, err)
  }
}

///|
impl @types.RepoFileSystem for WasiFs with fn readdir(_, path) {
  @fs.readdir(path[:], include_hidden=true) catch {
    err => raise io_error(path, err)
  }
}

///|
impl @types.RepoFileSystem for WasiFs with fn is_dir(_, path) {
  (@fs.kind(path[:]) is Directory) catch {
    _ => false
  }
}

///|
impl @types.RepoFileSystem for WasiFs with fn is_file(_, path) {
  (@fs.kind(path[:], follow_symlink=false) is (Regular | SymLink)) catch {
    _ => false
  }
}

///|
impl @types.RepoFileSystem for WasiFs with fn mtime(_, path) {
  let (sec, nsec) = @fs.mtime(path[:], follow_symlink=false) catch {
    err => raise io_error(path, err)
  }
  (sec.to_int(), nsec)
}

///|
fn stat_worktree_entry(path : String) -> @io.WorktreeEntryMeta? {
  let (fd, name) = @fs.resolve_path(path[:]) catch { _ => return None }
  let st = fd.path_filestat_get(@wasi.LookupFlags::new(), name) catch {
    _ => return None
  }
  let (kind, mode) = match st.filetype {
    Regular_file => (@io.WorktreeKindMeta::regular(), 0o100644)
    Symbolic_link => (@io.WorktreeKindMeta::symlink(), 0o120000)
    _ => return None
  }
  let @wasi.FileSize(size) = st.size
  let @wasi.TimeStamp(mtime) = st.mtim
  let @wasi.Device(dev) = st.dev
  let @wasi.Inode(ino) = st.ino
  Some(
    @io.WorktreeEntryMeta::new(
      kind,
      mode,
      Some(size.to_int()),
      Some((mtime / 1_000_000_000UL).to_int()),
      Some((mtime % 1_000_000_000UL).to_int()),
      dev=Some(dev.to_int()),
      ino=Some(ino.to_int()),
    ),
  )
}

///|
fn read_link(path : String) -> String? {
  let (dir, name) = @fs.resolve_path(path[:]) catch { _ => return None }
  for capacity = 256; capacity <= 65536; capacity = capacity * 2 {
    let buffer = FixedArray::make(capacity, b'\x00')
    let @wasi.Size(size) = dir.path_readlink(name, buffer~) catch {
      _ => return None
    }
    let length = size.to_int()
    if length < capacity {
      return Some(
        @utf8.decode_lossy(buffer.unsafe_reinterpret_as_bytes()[:length]),
      )
    }
  }
  None
}

///|
fn remove_created_tree(path : String) -> Unit raise {
  if @fs.kind(path[:], follow_symlink=false) is Directory {
    for entry in @fs.readdir(path[:], include_hidden=true) {
      remove_created_tree(@repo.join_path(path, entry))
    }
    @fs.rmdir(path[:])
  } else {
    @fs.remove(path[:])
  }
}

///|
fn install_io(cwd : String, env : Map[String, String]) -> Unit {
  @io.set_env_provider(
    @io.EnvProvider::new(key => env.get(key), () => Some(cwd)),
  )
  @io.set_worktree_probe(
    @io.WorktreeProbeProvider::new(
      async fn(_, path) noraise { stat_worktree_entry(path) },
      read_link,
      entry_meta_sync=(_, path) => stat_worktree_entry(path),
      lstat=stat_worktree_entry,
    ),
  )
  @io.set_worktree_writer(
    @io.WorktreeWriterProvider::new(
      (target, path) => {
        try {
          @fs.symlink(target=target[:], path[:])
          true
        } catch {
          _ => false
        }
      },
      (_, _) => false,
    ),
  )
}

///|
fn rename_path(from : String, to : String) -> Unit raise {
  let (from_fd, from_name) = @fs.resolve_path(from[:])
  let (to_fd, to_name) = @fs.resolve_path(to[:])
  from_fd.path_rename(from_name, to_fd, to_name)
}

///|
/// Hold a Git-style lock until the contents have been written and renamed.
fn write_locked(path : String, content : () -> Bytes raise) -> Unit raise {
  let lock = path + ".lock"
  let (dir, name) = @fs.resolve_path(lock[:])
  let open_flags = @wasi.OpenFlags::new().set(Create).set(Excl)
  let fd = dir.path_open(
    @wasi.LookupFlags::new(),
    name,
    open_flags,
    @wasi.Rights::new().set(Fd_write),
    @wasi.Rights::new(),
    @wasi.FdFlags::new(),
  )
  let mut closed = false
  let mut renamed = false
  defer {
    if !closed {
      fd.fd_close() catch {
        _ => ()
      }
    }
    if !renamed {
      @fs.remove(lock[:]) catch {
        _ => ()
      }
    }
  }
  write_output(fd, content())
  fd.fd_close()
  closed = true
  rename_path(lock, path)
  renamed = true
}
