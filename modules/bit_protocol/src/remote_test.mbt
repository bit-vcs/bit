///|
/// Tests for Git HTTP push protocol
test "Remote info_refs_url" {
  let remote = @bit_protocol.Remote::new("https://github.com/user/repo.git")
  debug_inspect(
    remote.info_refs_url(),
    content=(
      #|"https://github.com/user/repo/info/refs?service=git-receive-pack"
    ),
  )
}

///|
test "Remote info_refs_url without .git" {
  let remote = @bit_protocol.Remote::new("https://github.com/user/repo")
  debug_inspect(
    remote.info_refs_url(),
    content=(
      #|"https://github.com/user/repo/info/refs?service=git-receive-pack"
    ),
  )
}

///|
test "Remote receive_pack_url" {
  let remote = @bit_protocol.Remote::new("https://github.com/user/repo.git")
  debug_inspect(
    remote.receive_pack_url(),
    content=(
      #|"https://github.com/user/repo/git-receive-pack"
    ),
  )
}

///|
test "build_receive_pack_body" {
  let old_id = @bit.ObjectId::zero()
  let new_id = @bit.ObjectId::from_hex(
    "ce013625030ba8dba906f756967f9e9ca394464a",
  )
  let packfile = Bytes::from_array([b'P', b'A', b'C', b'K'])
  let req = @bit_protocol.PushRequest::new(
    old_id, new_id, "refs/heads/main", packfile,
  )
  let body = @bit_protocol.build_receive_pack_body(req)

  // Should start with pkt-line
  assert_true(body.length() > 4)

  // Should contain PACK at the end
  let pack_start = body.length() - 4
  debug_inspect(
    body[pack_start],
    content=(
      #|0x50
    ),
  ) // 'P'
  debug_inspect(
    body[pack_start + 1],
    content=(
      #|0x41
    ),
  ) // 'A'
  debug_inspect(
    body[pack_start + 2],
    content=(
      #|0x43
    ),
  ) // 'C'
  debug_inspect(
    body[pack_start + 3],
    content=(
      #|0x4b
    ),
  ) // 'K'
}

///|
test "parse_receive_pack_response success" {
  // Simulate successful response
  let lines : Array[Byte] = []

  // "unpack ok\n"
  let unpack_ok = @bit_protocol.pktline_encode("unpack ok\n")
  for b in unpack_ok {
    lines.push(b)
  }

  // "ok refs/heads/main\n"
  let ref_ok = @bit_protocol.pktline_encode("ok refs/heads/main\n")
  for b in ref_ok {
    lines.push(b)
  }

  // flush
  let flush = @bit_protocol.pktline_flush()
  for b in flush {
    lines.push(b)
  }
  let data = Bytes::from_array(
    FixedArray::makei(lines.length(), fn(i) { lines[i] }),
  )
  let result = Ok(@bit_protocol.parse_receive_pack_response(data)) catch {
    e => Err(e)
  }
  match result {
    Ok(msg) =>
      debug_inspect(
        msg,
        content=(
          #|"Push successful"
        ),
      )
    Err(e) => {
      let _ = e
      assert_true(false)
    }
  }
}

///|
test "parse_receive_pack_response failure" {
  let lines : Array[Byte] = []

  // "unpack error - invalid pack"
  let unpack_err = @bit_protocol.pktline_encode("unpack error - invalid pack\n")
  for b in unpack_err {
    lines.push(b)
  }
  let flush = @bit_protocol.pktline_flush()
  for b in flush {
    lines.push(b)
  }
  let data = Bytes::from_array(
    FixedArray::makei(lines.length(), fn(i) { lines[i] }),
  )
  let result = Ok(@bit_protocol.parse_receive_pack_response(data)) catch {
    e => Err(e)
  }
  match result {
    Ok(_) => assert_true(false)
    Err(@bit.GitError::ProtocolError(msg)) =>
      assert_true(msg.find("unpack error") is Some(_))
    Err(_) => assert_true(false)
  }
}

///|
test "parse_sideband" {
  // Channel 1 with data
  let data = Bytes::from_array([b'\x01', b'h', b'e', b'l', b'l', b'o'])
  let (channel, content) = @bit_protocol.parse_sideband(data)
  debug_inspect(channel, content="1")
  debug_inspect(content.length(), content="5")
}

///|
test "parse_sideband empty" {
  let data = Bytes::from_array([])
  let (channel, content) = @bit_protocol.parse_sideband(data)
  debug_inspect(channel, content="0")
  debug_inspect(content.length(), content="0")
}

///|
test "extract_capabilities" {
  // Simulate refs response with capabilities
  let line = "ce013625030ba8dba906f756967f9e9ca394464a refs/heads/main\u0000report-status side-band-64k\n"
  let pkt = @bit_protocol.pktline_encode(line)
  let flush = @bit_protocol.pktline_flush()
  let data : Array[Byte] = []
  for b in pkt {
    data.push(b)
  }
  for b in flush {
    data.push(b)
  }
  let caps = @bit_protocol.extract_capabilities(
    Bytes::from_array(FixedArray::makei(data.length(), fn(i) { data[i] })),
  )
  assert_true(caps.length() >= 2)
  assert_true(caps.contains("report-status"))
  assert_true(caps.contains("side-band-64k"))
}

///|
test "parse_symrefs_from_capabilities parses symref pairs" {
  let symrefs = @bit_protocol.parse_symrefs_from_capabilities([
    "report-status", "symref=HEAD:refs/heads/main", "symref=refs/remotes/origin/HEAD:refs/remotes/origin/main",
  ])
  @test.assert_eq(symrefs.get("HEAD"), Some("refs/heads/main"))
  @test.assert_eq(
    symrefs.get("refs/remotes/origin/HEAD"),
    Some("refs/remotes/origin/main"),
  )
}

///|
test "parse_symrefs_from_capabilities accepts symref-target capability" {
  let symrefs = @bit_protocol.parse_symrefs_from_capabilities([
    "ls-refs=unborn", "symref-target:refs/heads/main",
  ])
  @test.assert_eq(symrefs.get("HEAD"), Some("refs/heads/main"))
}

///|
test "ssh_remote_to_https converts scp-style ssh remote" {
  debug_inspect(
    @bit_protocol.ssh_remote_to_https("git@github.com:user/repo.git"),
    content=(
      #|Some("https://github.com/user/repo.git")
    ),
  )
}

///|
test "ssh_remote_to_https converts ssh:// remote" {
  debug_inspect(
    @bit_protocol.ssh_remote_to_https("ssh://git@github.com/user/repo.git"),
    content=(
      #|Some("https://github.com/user/repo.git")
    ),
  )
}

///|
test "ssh_remote_to_https drops explicit ssh port" {
  debug_inspect(
    @bit_protocol.ssh_remote_to_https("ssh://git@github.com:2222/user/repo.git"),
    content=(
      #|Some("https://github.com/user/repo.git")
    ),
  )
}

///|
test "ssh_remote_to_https returns none for non-ssh remotes" {
  debug_inspect(
    @bit_protocol.ssh_remote_to_https("https://github.com/user/repo.git"),
    content="None",
  )
  debug_inspect(
    @bit_protocol.ssh_remote_to_https("file:///tmp/repo.git"),
    content="None",
  )
}

///|
test "select_default_wants ignores zero oid refs in empty repo" {
  let zero = @bit.ObjectId::zero()
  let refs : Array[(@bit.ObjectId, String)] = [
    (zero, "HEAD"),
    (zero, "refs/heads/main"),
  ]
  let symrefs : Map[String, String] = { "HEAD": "refs/heads/main" }
  let wants = @bit_protocol.select_default_wants(refs, symrefs)
  @test.assert_eq(wants.length(), 0)
}

///|
test "select_default_ref ignores zero oid refs in empty repo" {
  let zero = @bit.ObjectId::zero()
  let refs : Array[(@bit.ObjectId, String)] = [
    (zero, "HEAD"),
    (zero, "refs/heads/main"),
  ]
  let symrefs : Map[String, String] = { "HEAD": "refs/heads/main" }
  @test.assert_eq(@bit_protocol.select_default_ref(refs, symrefs), None)
}

///|
test "select_default_ref keeps non-zero symref target" {
  let zero = @bit.ObjectId::zero()
  let main_id = @bit.ObjectId::from_hex(
    "1111111111111111111111111111111111111111",
  )
  let refs : Array[(@bit.ObjectId, String)] = [
    (zero, "HEAD"),
    (main_id, "refs/heads/main"),
  ]
  let symrefs : Map[String, String] = { "HEAD": "refs/heads/main" }
  @test.assert_eq(
    @bit_protocol.select_default_ref(refs, symrefs),
    Some(("refs/heads/main", main_id)),
  )
  let wants = @bit_protocol.select_default_wants(refs, symrefs)
  @test.assert_eq(wants.length(), 1)
  @test.assert_eq(wants[0].to_hex(), main_id.to_hex())
}
