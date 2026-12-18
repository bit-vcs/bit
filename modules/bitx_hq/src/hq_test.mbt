///|
test "RepoPath::parse: user/repo shorthand" {
  let result = @bitx_hq.parse_repo_url("mizchi/git")
  let _expected =
    #|Some({host: None, user: "mizchi", repo: "git", subdir: None})
  debug_inspect(
    result,
    content=(
      #|Some({ host: None, user: "mizchi", repo: "git", subdir: None })
    ),
  )
}

///|
test "RepoPath::parse: user/repo:subdir shorthand" {
  let result = @bitx_hq.parse_repo_url("mizchi/monorepo:packages/core")
  let _expected =
    #|Some({host: None, user: "mizchi", repo: "monorepo", subdir: Some("packages/core")})
  debug_inspect(
    result,
    content=(
      #|Some(
      #|  {
      #|    host: None,
      #|    user: "mizchi",
      #|    repo: "monorepo",
      #|    subdir: Some("packages/core"),
      #|  },
      #|)
    ),
  )
}

///|
test "RepoPath::parse: user/repo/path subdir" {
  let result = @bitx_hq.parse_repo_url("mizchi/monorepo/packages/core")
  let _expected =
    #|Some({host: None, user: "mizchi", repo: "monorepo", subdir: Some("packages/core")})
  debug_inspect(
    result,
    content=(
      #|Some(
      #|  {
      #|    host: None,
      #|    user: "mizchi",
      #|    repo: "monorepo",
      #|    subdir: Some("packages/core"),
      #|  },
      #|)
    ),
  )
}

///|
test "RepoPath::parse: github.com/user/repo/path subdir" {
  let result = @bitx_hq.parse_repo_url(
    "github.com/mizchi/monorepo/packages/core",
  )
  let _expected =
    #|Some({host: None, user: "mizchi", repo: "monorepo", subdir: Some("packages/core")})
  debug_inspect(
    result,
    content=(
      #|Some(
      #|  {
      #|    host: None,
      #|    user: "mizchi",
      #|    repo: "monorepo",
      #|    subdir: Some("packages/core"),
      #|  },
      #|)
    ),
  )
}

///|
test "RepoPath::parse: gitlab.com/user/repo/path subdir" {
  let result = @bitx_hq.parse_repo_url("gitlab.com/user/monorepo/packages/core")
  let _expected =
    #|Some({host: Some("gitlab.com"), user: "user", repo: "monorepo", subdir: Some("packages/core")})
  debug_inspect(
    result,
    content=(
      #|Some(
      #|  {
      #|    host: Some("gitlab.com"),
      #|    user: "user",
      #|    repo: "monorepo",
      #|    subdir: Some("packages/core"),
      #|  },
      #|)
    ),
  )
}

///|
test "RepoPath::parse: github.com/user/repo (normalized)" {
  let result = @bitx_hq.parse_repo_url("github.com/mizchi/git")
  let _expected =
    #|Some({host: None, user: "mizchi", repo: "git", subdir: None})
  debug_inspect(
    result,
    content=(
      #|Some({ host: None, user: "mizchi", repo: "git", subdir: None })
    ),
  )
}

///|
test "RepoPath::parse: gitlab.com/user/repo (other host)" {
  let result = @bitx_hq.parse_repo_url("gitlab.com/user/project")
  let _expected =
    #|Some({host: Some("gitlab.com"), user: "user", repo: "project", subdir: None})
  debug_inspect(
    result,
    content=(
      #|Some(
      #|  {
      #|    host: Some("gitlab.com"),
      #|    user: "user",
      #|    repo: "project",
      #|    subdir: None,
      #|  },
      #|)
    ),
  )
}

///|
test "RepoPath::parse: https URL" {
  let result = @bitx_hq.parse_repo_url("https://github.com/mizchi/git")
  let _expected =
    #|Some({host: None, user: "mizchi", repo: "git", subdir: None})
  debug_inspect(
    result,
    content=(
      #|Some({ host: None, user: "mizchi", repo: "git", subdir: None })
    ),
  )
}

///|
test "RepoPath::parse: https URL with .git" {
  let result = @bitx_hq.parse_repo_url("https://github.com/mizchi/git.git")
  let _expected =
    #|Some({host: None, user: "mizchi", repo: "git", subdir: None})
  debug_inspect(
    result,
    content=(
      #|Some({ host: None, user: "mizchi", repo: "git", subdir: None })
    ),
  )
}

///|
test "RepoPath::parse: https URL with tree path" {
  let result = @bitx_hq.parse_repo_url(
    "https://github.com/mizchi/monorepo/tree/main/packages/core",
  )
  let _expected =
    #|Some({host: None, user: "mizchi", repo: "monorepo", subdir: Some("packages/core")})
  debug_inspect(
    result,
    content=(
      #|Some(
      #|  {
      #|    host: None,
      #|    user: "mizchi",
      #|    repo: "monorepo",
      #|    subdir: Some("packages/core"),
      #|  },
      #|)
    ),
  )
}

///|
test "RepoPath::parse: SSH URL" {
  let result = @bitx_hq.parse_repo_url("git@github.com:mizchi/git.git")
  let _expected =
    #|Some({host: None, user: "mizchi", repo: "git", subdir: None})
  debug_inspect(
    result,
    content=(
      #|Some({ host: None, user: "mizchi", repo: "git", subdir: None })
    ),
  )
}

///|
test "RepoPath::parse: SSH URL gitlab" {
  let result = @bitx_hq.parse_repo_url("git@gitlab.com:user/project.git")
  let _expected =
    #|Some({host: Some("gitlab.com"), user: "user", repo: "project", subdir: None})
  debug_inspect(
    result,
    content=(
      #|Some(
      #|  {
      #|    host: Some("gitlab.com"),
      #|    user: "user",
      #|    repo: "project",
      #|    subdir: None,
      #|  },
      #|)
    ),
  )
}

///|
test "RepoPath::clone_url: HTTPS" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  debug_inspect(
    repo.clone_url(),
    content=(
      #|"https://github.com/mizchi/git.git"
    ),
  )
}

///|
test "RepoPath::clone_url: SSH" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  debug_inspect(
    repo.clone_url(ssh=true),
    content=(
      #|"git@github.com:mizchi/git.git"
    ),
  )
}

///|
test "RepoPath::clone_url: other host" {
  let repo = @bitx_hq.RepoPath::new("user", "project", host=Some("gitlab.com"))
  debug_inspect(
    repo.clone_url(),
    content=(
      #|"https://gitlab.com/user/project.git"
    ),
  )
}

///|
test "RepoPath::local_path: github.com normalized" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  debug_inspect(
    repo.local_path("/home/user/bhq"),
    content=(
      #|"/home/user/bhq/mizchi/git"
    ),
  )
}

///|
test "RepoPath::local_path: explicit github.com also normalized" {
  let repo = @bitx_hq.parse_repo_url("github.com/mizchi/git").unwrap()
  debug_inspect(
    repo.local_path("/home/user/bhq"),
    content=(
      #|"/home/user/bhq/mizchi/git"
    ),
  )
}

///|
test "RepoPath::local_path: other host includes host" {
  let repo = @bitx_hq.RepoPath::new("user", "project", host=Some("gitlab.com"))
  let _expected = "/home/user/bhq/gitlab.com/user/project"
  debug_inspect(
    repo.local_path("/home/user/bhq"),
    content=(
      #|"/home/user/bhq/gitlab.com/user/project"
    ),
  )
}

///|
test "RepoPath::needs_sparse" {
  let repo1 = @bitx_hq.RepoPath::new("mizchi", "git")
  let repo2 = @bitx_hq.RepoPath::new(
    "mizchi",
    "monorepo",
    subdir=Some("packages/core"),
  )
  debug_inspect(repo1.needs_sparse(), content="false")
  debug_inspect(repo2.needs_sparse(), content="true")
}

///|
test "load_config: BHQ_ROOT environment variable" {
  fn env_get(key : String) -> String? {
    if key == "BHQ_ROOT" {
      Some("/custom/path")
    } else {
      None
    }
  }

  fn bit_config_get(_key : String) -> String? {
    None
  }

  let config = @bitx_hq.load_config(env_get, bit_config_get)
  debug_inspect(
    config.root,
    content=(
      #|"/custom/path"
    ),
  )
}

///|
test "load_config: default bhq root" {
  fn env_get(_key : String) -> String? {
    None
  }

  fn bit_config_get(_key : String) -> String? {
    None
  }

  let config = @bitx_hq.load_config(env_get, bit_config_get)
  // Default is ~/bhq, but ~ is expanded to /home/user in tests
  debug_inspect(
    config.root,
    content=(
      #|"/home/user/bhq"
    ),
  )
}

///|
test "expand_home: with tilde" {
  let result = @bitx_hq.expand_home("~/repos")
  // In tests, home is /home/user
  debug_inspect(
    result,
    content=(
      #|"/home/user/repos"
    ),
  )
}

///|
test "expand_home: without tilde" {
  let result = @bitx_hq.expand_home("/absolute/path")
  debug_inspect(
    result,
    content=(
      #|"/absolute/path"
    ),
  )
}

///|
test "contract_home: with matching home" {
  let result = @bitx_hq.contract_home("/home/user/repos", "/home/user")
  debug_inspect(
    result,
    content=(
      #|"~/repos"
    ),
  )
}

///|
test "build_clone_command: simple" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  let options = @bitx_hq.HqGetOptions::default()
  let cmd = @bitx_hq.build_clone_command(
    repo, "/home/user/bhq/mizchi/git", options,
  )
  let _expected = "git clone https://github.com/mizchi/git.git /home/user/bhq/mizchi/git"
  debug_inspect(
    cmd,
    content=(
      #|"git clone https://github.com/mizchi/git.git /home/user/bhq/mizchi/git"
    ),
  )
}

///|
test "build_clone_command: shallow" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  let options = @bitx_hq.HqGetOptions::new(shallow=true)
  let cmd = @bitx_hq.build_clone_command(
    repo, "/home/user/bhq/mizchi/git", options,
  )
  let _expected = "git clone --depth=1 https://github.com/mizchi/git.git /home/user/bhq/mizchi/git"
  debug_inspect(
    cmd,
    content=(
      #|"git clone --depth=1 https://github.com/mizchi/git.git /home/user/bhq/mizchi/git"
    ),
  )
}

///|
test "build_clone_command: explicit depth" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  let options = @bitx_hq.HqGetOptions::new(depth=3)
  let cmd = @bitx_hq.build_clone_command(
    repo, "/home/user/bhq/mizchi/git", options,
  )
  let _expected = "git clone --depth=3 https://github.com/mizchi/git.git /home/user/bhq/mizchi/git"
  debug_inspect(
    cmd,
    content=(
      #|"git clone --depth=3 https://github.com/mizchi/git.git /home/user/bhq/mizchi/git"
    ),
  )
}

///|
test "build_clone_command: sparse checkout" {
  let repo = @bitx_hq.RepoPath::new(
    "mizchi",
    "monorepo",
    subdir=Some("packages/core"),
  )
  let options = @bitx_hq.HqGetOptions::default()
  let cmd = @bitx_hq.build_clone_command(
    repo, "/home/user/bhq/mizchi/monorepo", options,
  )
  let _expected = "git clone --no-checkout https://github.com/mizchi/monorepo.git /home/user/bhq/mizchi/monorepo && cd /home/user/bhq/mizchi/monorepo && git sparse-checkout init --cone && git sparse-checkout set /packages/core/"
  debug_inspect(
    cmd,
    content=(
      #|"git clone --no-checkout https://github.com/mizchi/monorepo.git /home/user/bhq/mizchi/monorepo && cd /home/user/bhq/mizchi/monorepo && git sparse-checkout init --cone && git sparse-checkout set /packages/core/"
    ),
  )
}

///|
test "build_clone_command: sparse checkout with depth" {
  let repo = @bitx_hq.RepoPath::new(
    "mizchi",
    "monorepo",
    subdir=Some("packages/core"),
  )
  let options = @bitx_hq.HqGetOptions::new(depth=2)
  let cmd = @bitx_hq.build_clone_command(
    repo, "/home/user/bhq/mizchi/monorepo", options,
  )
  let _expected = "git clone --no-checkout --depth=2 https://github.com/mizchi/monorepo.git /home/user/bhq/mizchi/monorepo && cd /home/user/bhq/mizchi/monorepo && git sparse-checkout init --cone && git sparse-checkout set /packages/core/"
  debug_inspect(
    cmd,
    content=(
      #|"git clone --no-checkout --depth=2 https://github.com/mizchi/monorepo.git /home/user/bhq/mizchi/monorepo && cd /home/user/bhq/mizchi/monorepo && git sparse-checkout init --cone && git sparse-checkout set /packages/core/"
    ),
  )
}

///|
test "hq_get: clone new repository" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  let config = @bitx_hq.HqConfig::new("/tmp/bhq")
  let options = @bitx_hq.HqGetOptions::default()
  fn exec(_cmd : String) -> (Int32, String, String) {
    (0, "", "")
  }

  fn path_exists(_path : String) -> Bool {
    false
  }

  let result = @bitx_hq.hq_get(repo, config, options, exec, path_exists)
  debug_inspect(result, content="Cloned(\"/tmp/bhq/mizchi/git\")")
}

///|
test "hq_get: clone new repository with explicit depth" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  let config = @bitx_hq.HqConfig::new("/tmp/bhq")
  let options = @bitx_hq.HqGetOptions::new(depth=2)
  let commands : Array[String] = []
  fn exec(cmd : String) -> (Int32, String, String) {
    commands.push(cmd)
    (0, "", "")
  }

  fn path_exists(_path : String) -> Bool {
    false
  }

  let result = @bitx_hq.hq_get(repo, config, options, exec, path_exists)
  debug_inspect(result, content="Cloned(\"/tmp/bhq/mizchi/git\")")
  @test.assert_eq(commands.length(), 1)
  @test.assert_eq(
    commands[0],
    "git clone --depth=2 https://github.com/mizchi/git.git /tmp/bhq/mizchi/git",
  )
}

///|
test "hq_get: skip existing without update" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  let config = @bitx_hq.HqConfig::new("/tmp/bhq")
  let options = @bitx_hq.HqGetOptions::default()
  fn exec(_cmd : String) -> (Int32, String, String) {
    (0, "", "")
  }

  fn path_exists(_path : String) -> Bool {
    true
  }

  let result = @bitx_hq.hq_get(repo, config, options, exec, path_exists)
  debug_inspect(result, content="Skipped(\"/tmp/bhq/mizchi/git\")")
}

///|
test "hq_get: unshallow existing repository before update" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  let config = @bitx_hq.HqConfig::new("/tmp/bhq")
  let options = @bitx_hq.HqGetOptions::new(update=true, unshallow=true)
  let commands : Array[String] = []
  fn exec(cmd : String) -> (Int32, String, String) {
    commands.push(cmd)
    (0, "", "")
  }

  fn path_exists(_path : String) -> Bool {
    true
  }

  let result = @bitx_hq.hq_get(repo, config, options, exec, path_exists)
  debug_inspect(result, content="Updated(\"/tmp/bhq/mizchi/git\")")
  @test.assert_eq(commands.length(), 2)
  @test.assert_eq(
    commands[0],
    "cd /tmp/bhq/mizchi/git && git fetch --unshallow",
  )
  @test.assert_eq(commands[1], "cd /tmp/bhq/mizchi/git && git pull --ff-only")
}

///|
test "hq_get: update existing with -u" {
  let repo = @bitx_hq.RepoPath::new("mizchi", "git")
  let config = @bitx_hq.HqConfig::new("/tmp/bhq")
  let options = @bitx_hq.HqGetOptions::new(update=true)
  fn exec(_cmd : String) -> (Int32, String, String) {
    (0, "", "")
  }

  fn path_exists(_path : String) -> Bool {
    true
  }

  let result = @bitx_hq.hq_get(repo, config, options, exec, path_exists)
  debug_inspect(result, content="Updated(\"/tmp/bhq/mizchi/git\")")
}

///|
test "parse_repo_path: user/repo" {
  let result = @bitx_hq.parse_repo_path("mizchi/git")
  let _expected =
    #|Some({host: None, user: "mizchi", repo: "git", subdir: None})
  debug_inspect(
    result,
    content=(
      #|Some({ host: None, user: "mizchi", repo: "git", subdir: None })
    ),
  )
}

///|
test "parse_repo_path: host/user/repo" {
  let result = @bitx_hq.parse_repo_path("gitlab.com/user/project")
  let _expected =
    #|Some({host: Some("gitlab.com"), user: "user", repo: "project", subdir: None})
  debug_inspect(
    result,
    content=(
      #|Some(
      #|  {
      #|    host: Some("gitlab.com"),
      #|    user: "user",
      #|    repo: "project",
      #|    subdir: None,
      #|  },
      #|)
    ),
  )
}
