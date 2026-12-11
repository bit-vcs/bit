// SPDX-License-Identifier: Apache-2.0
// Copyright (C) 2026 bit contributors

///|
/// The linear-memory Wasm build can run without a MoonBit-specific clock.
fn profile_enabled() -> Bool {
  false
}

///|
fn profile_start(_enabled : Bool) -> Unit {
  ()
}

///|
fn profile_lap(_enabled : Bool, _label : String, _start : Unit) -> Unit {
  ()
}
