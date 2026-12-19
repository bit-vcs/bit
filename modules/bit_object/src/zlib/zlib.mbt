// Thin zlib (RFC 1950) helpers for git objects and packfiles, built on
// `moonbitlang/core/compress/zlib`. Core's `@czlib.decompress` only accepts a
// whole stream; packfiles need to decode a stream that starts at an offset and
// learn where it ends, which `zlib_decompress_at` gets from the streaming
// `@czlib.Decoder` and its `unused_input` read-ahead.

///|
/// Default ceiling for decompressed output (256 MiB), guarding against
/// decompression bombs.
pub let default_max_decompressed_size : Int32 = 256 * 1024 * 1024

///|
pub using @czlib {type ZlibErrorKind}

///|
/// zlib decoding failure: core's `ZlibErrorKind` category plus a diagnostic.
pub(all) suberror ZlibError {
  ZlibError(ZlibErrorKind, String)
}

///|
pub impl Show for ZlibError with fn output(self, logger) {
  let ZlibError(_, msg) = self
  logger.write_string(msg)
}

///|
pub extend ZlibError with Show::{to_string, output}

///|
/// Compress `data` into a zlib stream (zlib level 6, the default).
pub fn zlib_compress(data : BytesView) -> Bytes {
  zlib_encode(data, 6)
}

///|
/// Compress `data` into a zlib stream with fast, low-effort settings
/// (zlib level 1, git's default for pack data).
pub fn zlib_compress_fast(data : BytesView) -> Bytes {
  zlib_encode(data, 1)
}

///|
/// Wrap `data` in a zlib stream made of DEFLATE stored (uncompressed) blocks.
pub fn zlib_compress_stored(data : BytesView) -> Bytes {
  zlib_encode(data, 0)
}

///|
/// Drive core's streaming zlib `Encoder` to completion. It only takes a
/// `level`, unlike `@czlib.compress`, whose `Strategy` dispatch keeps the
/// split/optimal block planners reachable and bloats tree-shaken JS bundles.
fn zlib_encode(data : BytesView, level : Int32) -> Bytes {
  let encoder = @czlib.Encoder(level~)
  let chunk = FixedArray::make(65536, b'\x00')
  let out = @buffer.Buffer(capacity=data.length() / 2 + 64)
  for consumed = 0 {
    let step = encoder.step(data[consumed:], chunk.mut_view(), action=Finish)
    out.write_bytes(Bytes::from_array(chunk[:step.produced]))
    if step.status is Done {
      break out.to_bytes()
    }
    continue consumed + step.consumed
  }
}

///|
/// First input slice offered to the decoder; doubled while it asks for more.
let decode_input_initial : Int32 = 1024

///|
/// Largest input slice offered at once (the decoder's own buffering limit).
let decode_input_max : Int32 = 65536

///|
/// Initial output capacity; doubled while the decoder asks for room, so a tiny
/// object doesn't pay for allocating and zeroing a large buffer.
let decode_output_initial : Int32 = 1024

///|
/// Decompress a complete zlib stream; trailing bytes are rejected.
pub fn zlib_decompress(
  data : BytesView,
  max_size~ : Int32 = default_max_decompressed_size,
) -> Bytes raise ZlibError {
  // Same decoder path as `zlib_decompress_at`; keeping a single inflate
  // implementation reachable keeps tree-shaken JS bundles small.
  let (out, end) = zlib_decompress_at(data, 0, max_size~)
  if end != data.length() {
    raise ZlibError(TrailingData, "zlib: trailing data after stream")
  }
  out
}

///|
/// Decompress the zlib stream that starts at `start` in `data`, returning the
/// decoded bytes and the offset just past the stream's Adler-32 trailer.
/// Bytes after the stream are left untouched.
pub fn zlib_decompress_at(
  data : BytesView,
  start : Int32,
  max_size~ : Int32 = default_max_decompressed_size,
) -> (Bytes, Int32) raise ZlibError {
  let len = data.length()
  if start < 0 || start > len {
    raise ZlibError(InvalidArgument, "zlib: start offset out of range")
  }
  if max_size < 0 {
    raise ZlibError(InvalidArgument, "zlib: max_size must be non-negative")
  }
  let decoder = @czlib.Decoder()
  // Decode straight into one growing buffer; one byte past `max_size` is
  // enough room to tell that the limit was exceeded. (Callers may pass the
  // largest `Int`, so neither this nor the doubling below may overflow.)
  let limit = if max_size < @int.max_value { max_size + 1 } else { max_size }
  let mut out = FixedArray::make(decode_output_initial.min(limit), b'\x00')
  let mut pos = start
  let mut produced = 0
  // Offer input in growing slices: when the stream ends, the decoder copies
  // whatever it accepted past the trailer, so a small object packed among
  // many others must not drag a large read-ahead along with it.
  let mut offer = decode_input_initial
  let mut ended = false
  for ;; {
    let input_end = if len - pos > offer { pos + offer } else { len }
    let step = decoder.step(data[pos:input_end], out.mut_view(start=produced)) catch {
      @czlib.ZlibError(kind, msg) => raise ZlibError(kind, msg)
    }
    pos += step.consumed
    produced += step.produced
    if produced > max_size {
      raise ZlibError(
        OutputLimitExceeded(
          limit=max_size.to_uint64(),
          observed=produced.to_uint64(),
        ),
        "zlib: decompressed size exceeds limit",
      )
    }
    match step.status {
      Done => break
      NeedMoreOutput =>
        if produced == out.length() {
          let grown_len = if out.length() <= limit / 2 {
            out.length() * 2
          } else {
            limit
          }
          let grown = FixedArray::make(grown_len, b'\x00')
          out.blit_to(grown, len=produced)
          out = grown
        }
      NeedMoreInput =>
        if pos < len {
          offer = (offer * 2).min(decode_input_max)
        } else if !ended {
          // Every byte has been offered: declaring EOF turns an incomplete
          // header, body or trailer into a `Truncated` error.
          ended = true
          ignore(
            decoder.check_end() catch {
              @czlib.ZlibError(kind, msg) => raise ZlibError(kind, msg)
            },
          )
        } else {
          raise ZlibError(Truncated, "zlib: truncated stream")
        }
    }
  }
  (Bytes::from_array(out[:produced]), pos - decoder.unused_input().length())
}

///|
/// Adler-32 checksum (RFC 1950).
pub fn adler32(data : BytesView) -> UInt32 {
  let mod_adler = 65521U
  // Largest n such that 255n(n+1)/2 + (n+1)(BASE-1) fits in 32 bits.
  let nmax = 5552
  let mut a = 1U
  let mut b = 0U
  let len = data.length()
  let mut i = 0
  while i < len {
    let end = if len - i > nmax { i + nmax } else { len }
    while i < end {
      a += data[i].to_uint()
      b += a
      i += 1
    }
    a %= mod_adler
    b %= mod_adler
  }
  (b << 16) | a
}
