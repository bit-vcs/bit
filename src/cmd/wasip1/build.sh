#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright (C) 2026 bit contributors
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
dep="$repo/_build/wasi-deps/wasip1"
revision=aa822e147135e37852804bd6124a2b0015164b1a
if [ ! -f "$dep/moon.mod" ]; then
  mkdir -p "$(dirname "$dep")"
  temp=$(mktemp -d "$(dirname "$dep")/wasip1.XXXXXX")
  trap 'rm -rf "$temp"' EXIT HUP INT TERM
  git -C "$temp" init -q
  git -C "$temp" fetch -q --depth 1 https://github.com/moonbit-community/wasip1.git "$revision"
  git -C "$temp" checkout -q --detach FETCH_HEAD
  # The MoonBit 1.0 toolchain uses .moonignore for publication filters.
  awk '/^options\(/ { exit } { print }' "$temp/moon.mod" > "$temp/moon.mod.new"
  mv "$temp/moon.mod.new" "$temp/moon.mod"
  mv "$temp" "$dep"
  trap - EXIT HUP INT TERM
fi
test "$(git -C "$dep" rev-parse HEAD)" = "$revision"
patch="$repo/src/cmd/wasip1/wasip1-filesystem.patch"
# WASI implementations may return EINVAL for an open non-preopen fd.
if ! git -C "$dep" apply --reverse --check "$patch" 2>/dev/null; then
  git -C "$dep" apply "$patch"
fi
target="$repo/_build/wasi-cli"
moon -C "$repo/src/cmd/wasip1" build --target wasm --release --target-dir "$target"
cp "$target/wasm/release/build/mizchi/bit_wasip1/bit_wasip1.wasm" "$repo/_build/bit.wasm"
chmod +x "$repo/_build/bit.wasm"
printf '%s\n' "$repo/_build/bit.wasm"
