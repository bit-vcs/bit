///|
test "roundtrip compress/decompress" {
  let data = Bytes::from_array(
    FixedArray::makei(10000, i => (i % 251 * 7 % 256).to_byte()),
  )
  for
    c in [
      zlib_compress(data),
      zlib_compress_fast(data),
      zlib_compress_stored(data),
    ] {
    assert_eq(zlib_decompress(c), data)
  }
  assert_true(zlib_compress_stored(data).length() >= data.length() + 6)
}

///|
test "decompress_at stops after trailer" {
  let a = b"hello hello hello"
  let b = b"world"
  let ca = zlib_compress(a)
  let cb = zlib_compress_stored(b)
  let joined = Bytes::from_array(
    FixedArray::from_array([..b"xy", ..ca, ..cb, ..b"!"]),
  )
  let (out_a, next) = zlib_decompress_at(joined, 2)
  assert_eq(out_a, a)
  assert_eq(next, 2 + ca.length())
  let (out_b, next2) = zlib_decompress_at(joined, next)
  assert_eq(out_b, b)
  assert_eq(next2, joined.length() - 1)
}

///|
test "decompress_at rejects bad input" {
  let c = zlib_compress(b"abcdef")
  let truncated = c[:c.length() - 1].to_owned()
  assert_true(fails(() => ignore(zlib_decompress_at(truncated, 0))))
  let corrupt = Bytes::from_array(
    FixedArray::from_array([..c[:c.length() - 1], c[c.length() - 1] ^ 1]),
  )
  assert_true(fails(() => ignore(zlib_decompress_at(corrupt, 0))))
  assert_true(
    fails(() => ignore(zlib_decompress(zlib_compress(b"x"), max_size=0))),
  )
  assert_true(fails(() => ignore(zlib_decompress_at(b"\x00\x00", 0))))
}

///|
test "adler32 known values" {
  assert_eq(adler32(b""), 1U)
  assert_eq(adler32(b"Wikipedia"), 0x11E60398U)
}

///|
fn fails(f : () -> Unit raise) -> Bool {
  try f() catch {
    _ => true
  } noraise {
    _ => false
  }
}

///|
test "decompress spans several input and output steps" {
  // Incompressible data keeps the stream larger than one input slice, and
  // the output is larger than one output chunk.
  let mut seed = 12345U
  let data = Bytes::from_array(
    FixedArray::makei(300000, _ => {
      seed = seed * 1103515245U + 12345U
      (seed >> 16).to_byte()
    }),
  )
  for c in [zlib_compress(data), zlib_compress_stored(data)] {
    assert_true(c.length() > decode_input_max)
    let joined = Bytes::from_array(FixedArray::from_array([..c, ..b"tail"]))
    let (out, next) = zlib_decompress_at(joined, 0)
    assert_eq(out, data)
    assert_eq(next, c.length())
  }
}

///|
test "decompress_at walks many small streams back to back" {
  let parts : Array[Bytes] = []
  let buf = @buffer.Buffer()
  for i in 0..<200 {
    let part = Bytes::from_array(
      FixedArray::makei(i % 37 + 1, j => ((i + j) % 256).to_byte()),
    )
    parts.push(part)
    buf.write_bytes(
      if i % 2 == 0 {
        zlib_compress(part)
      } else {
        zlib_compress_stored(part)
      },
    )
  }
  let joined = buf.to_bytes()
  let mut pos = 0
  for part in parts {
    let (out, next) = zlib_decompress_at(joined, pos)
    assert_eq(out, part)
    pos = next
  }
  assert_eq(pos, joined.length())
}

///|
test "max_size allows exactly the limit and rejects one byte more" {
  let data = Bytes::from_array(
    FixedArray::makei(100000, i => (i % 7).to_byte()),
  )
  let c = zlib_compress(data)
  assert_eq(zlib_decompress(c, max_size=100000), data)
  let err = try zlib_decompress(c, max_size=99999) catch {
    ZlibError(kind, _) => Some(kind)
  } noraise {
    _ => None
  }
  assert_true(err is Some(OutputLimitExceeded(..)))
}

///|
test "truncated body reports Truncated" {
  let data = Bytes::from_array(
    FixedArray::makei(5000, i => (i * 31 % 256).to_byte()),
  )
  let c = zlib_compress(data)
  for cut in [1, 2, c.length() / 2, c.length() - 4, c.length() - 1] {
    let err = try zlib_decompress_at(c[:cut].to_owned(), 0) catch {
      ZlibError(kind, _) => Some(kind)
    } noraise {
      _ => None
    }
    assert_true(err is Some(Truncated), msg="cut=\{cut}")
  }
}

///|
test "max_size of the largest Int does not overflow" {
  let data = b"no overflow here"
  assert_eq(zlib_decompress(zlib_compress(data), max_size=@int.max_value), data)
}
