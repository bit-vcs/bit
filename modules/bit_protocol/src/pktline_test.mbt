///|
/// Tests for Git pkt-line protocol
test "pktline encode simple" {
  let encoded = @bit_protocol.pktline_encode("hello\n")
  // Length = 6 + 4 = 10 = 0x000a
  inspect(
    encoded[0],
    content=(
      #|48
    ),
  ) // '0'
  inspect(
    encoded[1],
    content=(
      #|48
    ),
  ) // '0'
  inspect(
    encoded[2],
    content=(
      #|48
    ),
  ) // '0'
  inspect(
    encoded[3],
    content=(
      #|97
    ),
  ) // 'a'
  inspect(
    encoded[4],
    content=(
      #|104
    ),
  ) // 'h'
  inspect(
    encoded[9],
    content=(
      #|10
    ),
  ) // '\n'
}

///|
test "pktline flush" {
  let flush = @bit_protocol.pktline_flush()
  inspect(flush.length(), content="4")
  inspect(
    flush[0],
    content=(
      #|48
    ),
  )
  inspect(
    flush[1],
    content=(
      #|48
    ),
  )
  inspect(
    flush[2],
    content=(
      #|48
    ),
  )
  inspect(
    flush[3],
    content=(
      #|48
    ),
  )
}

///|
test "pktline delim" {
  let delim = @bit_protocol.pktline_delim()
  inspect(delim.length(), content="4")
  inspect(
    delim[0],
    content=(
      #|48
    ),
  )
  inspect(
    delim[1],
    content=(
      #|48
    ),
  )
  inspect(
    delim[2],
    content=(
      #|48
    ),
  )
  inspect(
    delim[3],
    content=(
      #|49
    ),
  )
}

///|
test "pktline decode simple" {
  // "000ahello\n"
  let data = Bytes::from_array([
    b'0', b'0', b'0', b'a', b'h', b'e', b'l', b'l', b'o', b'\n',
  ])
  let result = @bit_protocol.pktline_decode(data)
  inspect(result.length(), content="1")
  let (payload, is_flush) = result[0]
  inspect(is_flush, content="false")
  inspect(payload.length(), content="6")
}

///|
test "pktline decode with flush" {
  // "000ahello\n0000"
  let data = Bytes::from_array([
    b'0', b'0', b'0', b'a', b'h', b'e', b'l', b'l', b'o', b'\n', b'0', b'0', b'0',
    b'0',
  ])
  let result = @bit_protocol.pktline_decode(data)
  inspect(result.length(), content="2")
  let (_, is_flush1) = result[0]
  let (_, is_flush2) = result[1]
  inspect(is_flush1, content="false")
  inspect(is_flush2, content="true")
}

///|
test "pktline encode decode roundtrip" {
  let original = "test message\n"
  let encoded = @bit_protocol.pktline_encode(original)
  let decoded = @bit_protocol.pktline_decode(encoded)
  inspect(decoded.length(), content="1")
  let (payload, is_flush) = decoded[0]
  inspect(is_flush, content="false")
  let result = StringBuilder()
  for b in payload {
    result.write_char(b.to_int().unsafe_to_char())
  }
  inspect(
    result.to_string(),
    content=(
      #|test message
      #|
    ),
  )
}

///|
test "build ref update" {
  let old_id = @bit.ObjectId::zero()
  let new_id = @bit.ObjectId::from_hex(
    "ce013625030ba8dba906f756967f9e9ca394464a",
  )
  let cmd = @bit_protocol.build_ref_update(
    old_id, new_id, "refs/heads/main", "report-status",
  )
  assert_true(cmd.has_prefix("0000000000000000000000000000000000000000"))
  assert_true(cmd.find("ce013625030ba8dba906f756967f9e9ca394464a") is Some(_))
  assert_true(cmd.find("refs/heads/main") is Some(_))
  assert_true(cmd.find("report-status") is Some(_))
}

///|
test "build ref update simple" {
  let old_id = @bit.ObjectId::zero()
  let new_id = @bit.ObjectId::from_hex(
    "ce013625030ba8dba906f756967f9e9ca394464a",
  )
  let cmd = @bit_protocol.build_ref_update_simple(
    old_id, new_id, "refs/heads/main",
  )
  inspect(
    cmd,
    content=(
      #|0000000000000000000000000000000000000000 ce013625030ba8dba906f756967f9e9ca394464a refs/heads/main
      #|
    ),
  )
}

///|
test "pktline encode bytes" {
  let data = Bytes::from_array([b'\x00', b'\x01', b'\x02'])
  let encoded = @bit_protocol.pktline_encode_bytes(data)
  // Length = 3 + 4 = 7 = 0x0007
  inspect(
    encoded[0],
    content=(
      #|48
    ),
  )
  inspect(
    encoded[1],
    content=(
      #|48
    ),
  )
  inspect(
    encoded[2],
    content=(
      #|48
    ),
  )
  inspect(
    encoded[3],
    content=(
      #|55
    ),
  ) // '7'
  inspect(
    encoded[4],
    content=(
      #|0
    ),
  )
  inspect(
    encoded[5],
    content=(
      #|1
    ),
  )
  inspect(
    encoded[6],
    content=(
      #|2
    ),
  )
}
