// SPDX-License-Identifier: Apache-2.0
// Copyright (C) 2026 bit contributors

import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readlinkSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { WASI } from "node:wasi";

const script = fileURLToPath(import.meta.url);
const artifact = new URL("../../../_build/bit.wasm", import.meta.url);

if (process.argv[2] === "--run") {
  const [sandbox, cwd, ...args] = process.argv.slice(3);
  const wasi = new WASI({
    version: "preview1",
    args: ["bit.wasm", ...args],
    env: { PWD: cwd, HOME: "/home" },
    preopens: { "/": sandbox },
    returnOnExit: true,
  });
  const { instance } = await WebAssembly.instantiate(readFileSync(artifact), wasi.getImportObject());
  process.exitCode = wasi.start(instance);
} else {
  const mod = new WebAssembly.Module(readFileSync(artifact));
  assert(WebAssembly.Module.imports(mod).every((entry) => entry.module === "wasi_snapshot_preview1"));
  const sandbox = mkdtempSync(join(tmpdir(), "bit-wasi-"));
  try {
    test(sandbox);
  } finally {
    rmSync(sandbox, { recursive: true, force: true });
  }
}

function test(sandbox) {
  const work = join(sandbox, "work");
  const file = join(work, "file");
  const central = join(sandbox, "central.git");
  const git = (...args) => execFileSync("git", args, { cwd: work, encoding: "utf8" }).trim();
  const run = (cwd, ...args) => spawnSync(
    process.execPath, ["--no-warnings", script, "--run", sandbox, cwd, ...args],
    { encoding: "utf8" },
  );
  const runOk = (cwd, ...args) => {
    const result = run(cwd, ...args);
    assert.equal(result.status, 0, `${args.join(" ")}\n${result.stderr}`);
    return result.stdout.trimEnd();
  };
  const bit = (...args) => runOk("/work", ...args);

  mkdirSync(join(sandbox, "home"));
  runOk("/", "config", "--global", "user.name", "Bit Tester");
  runOk("/", "config", "--global", "user.email", "bit@example.invalid");
  runOk("/", "init", "-b", "main", "work");
  assert.equal(bit("config", "--global", "--get", "user.name"), "Bit Tester");
  bit("config", "user.name", "Local Tester");
  writeFileSync(file, "first\n");
  symlinkSync("file", join(work, "symlink"));
  assert.equal(bit("status", "--short"), "?? file\n?? symlink");
  bit("add", "-A");
  assert.match(bit("diff", "--cached"), /^\+first$/m);
  bit("commit", "-m", "initial");
  assert.equal(bit("rev-parse", "HEAD"), git("rev-parse", "HEAD"));
  assert.equal(git("log", "-1", "--format=%an <%ae>"), "Local Tester <bit@example.invalid>");
  assert.match(git("ls-tree", "HEAD", "symlink"), /^120000 blob /);
  assert.equal(git("cat-file", "-p", "HEAD:symlink"), "file");
  assert.equal(bit("status", "--short"), "");
  assert.equal(bit("ls-files"), "file\nsymlink");
  rmSync(join(work, "symlink"));
  bit("restore", "symlink");
  assert.equal(readlinkSync(join(work, "symlink")), "file");

  bit("branch", "topic");
  bit("switch", "topic");
  writeFileSync(file, "second\n");
  bit("commit", "-am", "second");
  assert.match(bit("show"), /^\+second$/m);
  assert.match(bit("diff", "main", "topic"), /^\+second$/m);
  bit("switch", "main");
  writeFileSync(join(work, "other"), "main-only\n");
  bit("add", "other");
  bit("commit", "-m", "main work");
  assert.equal(readlinkSync(join(work, "symlink")), "file");
  assert.equal(git("cat-file", "-p", "topic:symlink"), "file");
  assert.equal(git("cat-file", "-p", "HEAD:symlink"), "file");
  bit("merge", "topic");
  assert.equal(git("log", "-1", "--format=%s"), "Merge topic");
  assert.equal(git("log", "-1", "--format=%an"), "Local Tester");
  bit("tag", "v1");
  assert.equal(git("rev-parse", "v1"), bit("rev-parse", "HEAD"));
  assert.equal(bit("cat-file", "-p", "HEAD:file"), "second");
  assert.equal(bit("hash-object", "file"), git("hash-object", "file"));

  writeFileSync(file, "saved by stash\n");
  bit("stash", "push", "-m", "save work");
  assert.match(bit("stash", "list"), /save work/);
  assert.equal(readFileSync(file, "utf8"), "second\n");
  bit("stash", "pop");
  assert.equal(readFileSync(file, "utf8"), "saved by stash\n");
  assert.equal(bit("stash", "list"), "");
  bit("restore", "file");
  bit("mv", "other", "moved");
  bit("rm", "-f", "moved");
  bit("reset", "--hard", "HEAD");
  assert.equal(bit("status", "--short"), "");
  assert(existsSync(join(work, "other")));

  git("init", "--bare", "--initial-branch=main", central);
  bit("remote", "add", "origin", "/central.git");
  bit("push");
  runOk("/", "clone", "/central.git", "clone");
  const cloned = (...args) => runOk("/clone", ...args);
  assert.equal(cloned("rev-parse", "HEAD"), bit("rev-parse", "HEAD"));
  assert.equal(readFileSync(join(sandbox, "clone", "file"), "utf8"), "second\n");
  writeFileSync(join(sandbox, "clone", "file"), "third\n");
  cloned("commit", "-am", "third");
  cloned("push");
  const refused = run("/work", "push");
  assert.notEqual(refused.status, 0);
  assert.match(refused.stderr, /non-fast-forward/);
  bit("fetch");
  bit("pull");
  assert.equal(readFileSync(file, "utf8"), "third\n");
  assert.equal(bit("rev-parse", "HEAD"), cloned("rev-parse", "HEAD"));
  assert.equal(bit("status", "--short"), "");
  git("fsck", "--strict");
  git("--git-dir=" + central, "fsck", "--strict");
  git("-C", join(sandbox, "clone"), "fsck", "--strict");
  console.log("WASI CLI smoke passed");
}
