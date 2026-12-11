<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (C) 2026 bit contributors -->

# bit for WASI Preview 1

Use the `bit.wasm` release asset with its `bit.wasm.sha256` checksum. To
build the same command locally, use the MoonBit toolchain pinned by
`flake.lock` and run these commands from the repository root:

```sh
./src/cmd/wasip1/build.sh
node src/cmd/wasip1/smoke.mjs
```

The executable is `_build/bit.wasm`. The smoke test runs it in Node's WASI
host against a temporary directory and checks the repositories with native
Git. The build pins the WASI bindings to a source revision. The bindings
are downloaded to `_build/wasi-deps` on the first build.

GitHub Release assets support direct downloads and server-side requests.
For browser-side `fetch()`, serve the file from the page origin or a mirror
that includes an `Access-Control-Allow-Origin` header.

To use it in unkernel, expose the artifact in the guest and enable
`--wasi`. For example, from the unkernel checkout:

```sh
node js/cli.ts --wasi --mount /absolute/path/to/bit/_build:/mnt/bit:ro
```

Run the following in the guest:

```sh
cp /mnt/bit/bit.wasm /tmp/bit.wasm
chmod +x /tmp/bit.wasm
export KWWASI_CWD=off
/tmp/bit.wasm --help
/tmp/bit.wasm -C /path/to/repo status --short
```

The CLI uses the shell's absolute `PWD`. `-C` selects a directory after
startup. `KWWASI_CWD=off` makes unkernel resolve WASI paths against its root
preopen. A standalone WASI runtime needs a root preopen for the same
paths and may supply a different host directory behind that preopen.

The command implements the local worktree and object operations listed
by `--help`. It uses bit-lib for Git semantics and the WASI filesystem
for the worktree and object database. File modes are limited by Preview 1,
which has no chmod or POSIX permission bits in filestat. New repositories
use `core.filemode=false` and the CLI handles symbolic links where the host
supports them. It reads local and global config files and accepts
`GIT_AUTHOR_*` and `GIT_COMMITTER_*` name and email overrides.

`clone`, `fetch`, `pull`, and `push` transfer branch history through local
repository paths. This path supports complete SHA-1 repositories,
fast-forward pulls, and fast-forward pushes to bare repositories.
HTTP and SSH transports require an outbound connection API beyond
WASI Preview 1.
