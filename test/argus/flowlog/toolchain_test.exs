defmodule Argus.FlowLog.ToolchainTest do
  @moduledoc """
  What a collection removes of the toolchains (`Argus.FlowLog.Toolchain.stale/2`):
  toolchains of other sources or another Rust, never the current one, and
  nothing else a cache root holds, wherever `ARGUS_FLOWLOG_DIR` points. And
  that a build stops with the VM running it.

  In a peer (`Argus.Test.Peer`): `ARGUS_FLOWLOG_DIR` is VM-wide, and the
  build's VM is stopped.
  """
  use ExUnit.Case, async: true
  use Argus.Test.Peer

  alias Argus.FlowLog.{Prebuilt, Toolchain}
  alias Argus.Test.Peer

  @moduletag :tmp_dir

  setup do
    %{peer: Peer.start!()}
  end

  defp toolchain!(root, name) do
    for sub <- ~w(engines sources), do: File.mkdir_p!(Path.join([root, name, sub]))
    Path.join(root, name)
  end

  test "lists toolchains other than the current one, and nothing else", %{
    peer: peer,
    tmp_dir: tmp
  } do
    current = String.duplicate("c", 24)
    old = toolchain!(tmp, String.duplicate("a", 24))
    older = toolchain!(tmp, String.duplicate("b", 24))
    _ = toolchain!(tmp, current)
    # Shaped like a toolchain's name, but not made by one.
    File.mkdir_p!(Path.join(tmp, String.duplicate("d", 24)))
    # A user's own directory, toolchain-shaped inside.
    _ = toolchain!(tmp, "notes")
    File.write!(Path.join(tmp, String.duplicate("e", 24)), "a file")

    Peer.run(peer, fn ->
      System.put_env("ARGUS_FLOWLOG_DIR", tmp)
      assert Toolchain.stale(Toolchain.root(), current) == [old, older]
      assert Toolchain.stale(Toolchain.root(), nil) == [old, older, Path.join(tmp, current)]
    end)
  end

  test "a root that does not exist holds no toolchain", %{peer: peer, tmp_dir: tmp} do
    Peer.run(peer, fn ->
      System.put_env("ARGUS_FLOWLOG_DIR", Path.join(tmp, "absent"))
      assert Toolchain.stale(Toolchain.root(), nil) == []
    end)
  end

  defp alive?(pid), do: match?({_, 0}, System.cmd("kill", ["-0", pid], stderr_to_stdout: true))

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(50) && eventually(fun, tries - 1)
    end
  end

  test "a build stops, with the compilers it started, when the VM running it does",
       %{peer: peer, tmp_dir: tmp} do
    # A `cargo` that starts a compiler and waits on it.
    pidfile = Path.join(tmp, "compiler.pid")
    cargo = Path.join(tmp, "cargo")
    File.write!(cargo, "#!/bin/sh\nsleep 600 &\necho $! > '#{pidfile}'\nwait\n")
    File.chmod!(cargo, 0o755)
    crate = Path.join(tmp, "crate")
    File.mkdir_p!(crate)

    toolchain = %Toolchain{
      dir: tmp,
      key: "test",
      kind: :rust,
      cargo: cargo,
      rustc: "rustc",
      rustc_version: "0"
    }

    Peer.run(peer, fn ->
      spawn(fn ->
        Toolchain.cargo_build(toolchain, crate, [], Path.join(tmp, "build.log"), :test)
      end)

      :ok
    end)

    assert eventually(fn -> File.exists?(pidfile) and File.read!(pidfile) != "" end)
    compiler = pidfile |> File.read!() |> String.trim()
    assert alive?(compiler)

    :peer.stop(peer)
    assert eventually(fn -> not alive?(compiler) end)
  end

  test "offline, Cargo builds without fetching", %{peer: peer, tmp_dir: tmp} do
    args = Path.join(tmp, "args")
    cargo = Path.join(tmp, "cargo")
    File.write!(cargo, "#!/bin/sh\necho \"$*\" >> \"#{args}\"\n")
    File.chmod!(cargo, 0o755)
    crate = Path.join(tmp, "crate")
    File.mkdir_p!(crate)

    toolchain = %Toolchain{
      dir: tmp,
      key: "test",
      kind: :rust,
      cargo: cargo,
      rustc: cargo,
      rustc_version: ""
    }

    Peer.run(peer, fn ->
      log = Path.join(tmp, "build.log")
      assert :ok = Toolchain.cargo_build(toolchain, crate, ["tool"], log, :tool)
      System.put_env("ARGUS_OFFLINE", "1")
      assert :ok = Toolchain.cargo_build(toolchain, crate, ["tool"], log, :tool)
    end)

    assert [online, offline] = args |> File.read!() |> String.split("\n", trim: true)
    refute online =~ "--offline"
    assert offline =~ "--offline"
  end

  test "a build for another target is its own toolchain, and Cargo builds for it",
       %{peer: peer, tmp_dir: tmp} do
    args = Path.join(tmp, "args")
    cargo = Path.join(tmp, "cargo")
    File.write!(cargo, "#!/bin/sh\necho \"$*\" >> \"#{args}\"\n")
    File.chmod!(cargo, 0o755)
    crate = Path.join(tmp, "crate")
    File.mkdir_p!(crate)
    rust = %{cargo: cargo, rustc: cargo, rustc_version: "release: 1.90.0"}
    toolchain = struct!(Toolchain, Map.merge(rust, %{dir: tmp, key: "test", kind: :rust}))
    target = "aarch64-unknown-linux-musl"

    {host, built} =
      Peer.run(peer, fn ->
        host = Toolchain.key(rust)
        System.put_env("ARGUS_FLOWLOG_TARGET", target)
        log = Path.join(tmp, "build.log")
        assert :ok = Toolchain.cargo_build(toolchain, crate, ["tool"], log, :tool)
        {host, {Toolchain.key(rust), Toolchain.built(toolchain, "tool")}}
      end)

    assert {key, path} = built
    refute key == host
    assert path == Path.join([tmp, "target", target, "release", "tool"])
    assert File.read!(args) =~ "--target #{target}"
  end

  test "a build of the tool that fails is tried once per VM, however many ask, and says why first",
       %{peer: peer, tmp_dir: tmp} do
    runs = Path.join(tmp, "cargo-runs")
    bin = Path.join(tmp, "bin")
    File.mkdir_p!(bin)

    # A Rust whose builds fail as they do without a C compiler: one cause,
    # and a consequence per crate.
    File.write!(Path.join(bin, "cargo"), """
    #!/bin/sh
    echo run >> "#{runs}"
    sleep 0.3
    echo "error: linker \\`cc\\` not found"
    for crate in quote serde libc; do
      echo "error: could not compile \\`$crate\\` (build script) due to 1 previous error"
    done
    exit 101
    """)

    File.write!(Path.join(bin, "rustc"), "#!/bin/sh\necho 'release: 1.90.0'\n")
    for exe <- ~w(cargo rustc), do: File.chmod!(Path.join(bin, exe), 0o755)

    Peer.run(peer, fn ->
      System.put_env("ARGUS_FLOWLOG_DIR", Path.join(tmp, "root"))
      System.put_env("ARGUS_CARGO", Path.join(bin, "cargo"))
      System.put_env("ARGUS_FLOWLOG_PREBUILT", "0")

      # Every analysis of a run asks at once.
      assert [{:error, {:build_failed, :tool, _log, tail} = reason} | others] =
               1..3
               |> Task.async_stream(fn _ -> Toolchain.ensure(progress: false) end)
               |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.all?(others, &(&1 == {:error, reason}))

      assert tail =~ ~r/\Aerror: linker `cc` not found\n\(and 3 crate\(s\) could not compile\)\n/
      assert Toolchain.describe(reason) =~ "install gcc or clang"

      assert {:error, ^reason} = Toolchain.ensure(progress: false)
      assert File.read!(runs) == "run\n"

      assert :ok = Toolchain.forget_failures()
      assert {:error, {:build_failed, :tool, _, _}} = Toolchain.ensure(progress: false)
      assert File.read!(runs) == "run\nrun\n"
    end)
  end

  # A VM that never saw the build fail: what `ensure/1` keeps of it, forgotten.
  defp new_vm do
    for {{Toolchain, :ensured, _, _, _, _} = memo, _} <- :persistent_term.get(),
        do: :persistent_term.erase(memo)
  end

  test "a build that failed is not tried again by a later run for an hour, and says its cause",
       %{peer: peer, tmp_dir: tmp} do
    runs = Path.join(tmp, "cargo-runs")
    bin = Path.join(tmp, "bin")
    File.mkdir_p!(bin)

    # A machine that cannot fetch FlowLog: Cargo names what it was
    # fetching first, and what went wrong last.
    File.write!(Path.join(bin, "cargo"), """
    #!/bin/sh
    echo run >> "#{runs}"
    echo "    Updating git repository"
    echo "error: failed to get \\`flowlog-build\\` as a dependency of package \\`tool\\`"
    echo
    echo "Caused by:"
    echo "  unable to update https://example.invalid/flowlog"
    echo
    echo "Caused by:"
    echo "  revision 0123abcd not found"
    exit 101
    """)

    File.write!(Path.join(bin, "rustc"), "#!/bin/sh\necho 'release: 1.90.0'\n")
    for exe <- ~w(cargo rustc), do: File.chmod!(Path.join(bin, exe), 0o755)
    root = Path.join(tmp, "root")

    Peer.run(peer, fn ->
      System.put_env("ARGUS_FLOWLOG_DIR", root)
      System.put_env("ARGUS_CARGO", Path.join(bin, "cargo"))
      System.put_env("ARGUS_FLOWLOG_PREBUILT", "0")

      assert {:error, {:build_failed, :tool, log, tail} = reason} =
               Toolchain.ensure(progress: false)

      assert tail ==
               "error: failed to get `flowlog-build` as a dependency of package `tool`\n" <>
                 "  caused by: unable to update https://example.invalid/flowlog\n" <>
                 "  caused by: revision 0123abcd not found"

      message = Toolchain.describe(reason)
      assert message =~ log
      assert message =~ "`mix argus.flowlog build` tries at once"

      # Another run, within the hour: the same answer, and no build.
      new_vm()
      assert {:error, ^reason} = Toolchain.ensure(progress: false)
      assert File.read!(runs) == "run\n"

      # An hour on, a run builds again.
      [failed] = Path.wildcard(Path.join(root, "*/tool.failed"))
      File.touch!(failed, System.os_time(:second) - 3600)
      new_vm()
      assert {:error, ^reason} = Toolchain.ensure(progress: false)
      assert File.read!(runs) == "run\nrun\n"

      # And at once when asked to forget, as `mix argus.flowlog build` does.
      assert :ok = Toolchain.forget_failures()
      assert Path.wildcard(Path.join(root, "*/tool.failed")) == []
      assert {:error, ^reason} = Toolchain.ensure(progress: false)
      assert File.read!(runs) == "run\nrun\nrun\n"
    end)
  end

  test "a cache root that cannot be made says so, and where to put it instead",
       %{peer: peer, tmp_dir: tmp} do
    locked = Path.join(tmp, "locked")
    File.mkdir_p!(locked)
    File.chmod!(locked, 0o500)
    on_exit(fn -> File.chmod(locked, 0o700) end)
    root = Path.join(locked, "flowlog")

    # A Rust that is never run: the root is made before anything builds,
    # whether or not the release's bundle matches these sources.
    bin = Path.join(tmp, "bin")
    File.mkdir_p!(bin)
    File.write!(Path.join(bin, "cargo"), "#!/bin/sh\nexit 101\n")
    File.write!(Path.join(bin, "rustc"), "#!/bin/sh\necho 'release: 1.90.0'\n")
    for exe <- ~w(cargo rustc), do: File.chmod!(Path.join(bin, exe), 0o755)

    Peer.run(peer, fn ->
      System.put_env("ARGUS_FLOWLOG_DIR", root)
      System.put_env("ARGUS_CARGO", Path.join(bin, "cargo"))

      assert {:error, {:unwritable_root, ^root, detail} = reason} =
               Toolchain.ensure(progress: false)

      assert detail =~ "permission denied"
      message = Toolchain.describe(reason)
      assert message =~ "cannot create it (permission denied)"
      assert message =~ "set ARGUS_FLOWLOG_DIR to a directory you can write"
      refute message =~ "belong to you"
    end)
  end

  test "a crate a killed build left goes, and a live build's stays", %{tmp_dir: tmp} do
    toolchain = %Toolchain{
      dir: tmp,
      key: "test",
      kind: :rust,
      cargo: nil,
      rustc: nil,
      rustc_version: nil
    }

    crates = Toolchain.tmp(toolchain)

    # A process that has exited, so its pid names none (until reused).
    {pid, 0} = System.cmd("/bin/sh", ["-c", "sh -c 'echo $$' "])
    gone = Path.join(crates, "crate-#{String.trim(pid)}-1")
    live = Path.join(crates, "crate-#{:os.getpid()}-2")
    # Another VM's build, still running.
    port = Port.open({:spawn_executable, System.find_executable("sleep")}, args: ["30"])
    {:os_pid, other} = Port.info(port, :os_pid)
    busy = Path.join(crates, "crate-#{other}-3")
    mine = Path.join(crates, "notes")

    for dir <- [gone, live, busy, mine], do: File.mkdir_p!(Path.join(dir, "src"))

    assert :ok = Toolchain.sweep_crates(toolchain)
    refute File.exists?(gone)
    assert File.dir?(live)
    assert File.dir?(busy)
    assert File.dir?(mine)
    System.cmd("kill", [to_string(other)])
  end

  test "every Linux of an architecture shares its static bundle" do
    for {arch, triple} <- [
          {"x86_64-pc-linux-gnu", "x86_64-unknown-linux-musl"},
          {"x86_64-pc-linux-musl", "x86_64-unknown-linux-musl"},
          {"aarch64-unknown-linux-gnu", "aarch64-unknown-linux-musl"},
          {"aarch64-unknown-linux-musl", "aarch64-unknown-linux-musl"},
          {"aarch64-apple-darwin23.6.0", "aarch64-apple-darwin"}
        ],
        do: assert(Prebuilt.platform(arch) == {:ok, triple})

    assert {:error, {:unsupported_platform, _}} = Prebuilt.platform("riscv64-unknown-linux-gnu")
  end

  test "a glibc Linux takes the static bundle first, and a glibc one where none is offered" do
    assert Prebuilt.triples("x86_64-pc-linux-gnu") ==
             {:ok, ["x86_64-unknown-linux-musl", "x86_64-unknown-linux-gnu"]}

    assert Prebuilt.triples("aarch64-unknown-linux-gnu") ==
             {:ok, ["aarch64-unknown-linux-musl", "aarch64-unknown-linux-gnu"]}

    # Nothing linked against glibc runs on a musl system, nor on a Mac.
    assert Prebuilt.triples("x86_64-pc-linux-musl") == {:ok, ["x86_64-unknown-linux-musl"]}
    assert Prebuilt.triples("aarch64-apple-darwin23.6.0") == {:ok, ["aarch64-apple-darwin"]}
  end

  describe "why there are no engines" do
    @url "https://example.com/argus-flowlog.tar.gz"

    test "a bundle that could not be used comes first, and Rust as the other way" do
      failed =
        {:recently_failed, @url, 90,
         "cannot connect to github.com:443: non-existing domain (nxdomain)",
         "/cache/prebuilt/abc.failed"}

      message =
        Toolchain.describe({:no_engines, {:rust_missing, "cargo was not found on PATH"}, failed})

      assert message =~
               ~r/^argus runs its analyses on FlowLog engines, and could not use the prebuilt/

      assert message =~ "failed a minute ago (cannot connect to github.com:443"
      assert message =~ "or once /cache/prebuilt/abc.failed is removed"
      assert message =~ "with Rust 1.88.0 or newer, and cargo was not found on PATH: install"
      assert length(String.split(message, @url)) == 2
    end

    test "without a bundle to use, Rust comes first" do
      for reason <- [:disabled, :none, {:no_bundle, "riscv64gc-unknown-linux-gnu"}] do
        message =
          Toolchain.describe({:no_engines, {:rust_too_old, "1.70.0", "1.88.0"}, reason})

        assert message =~ ~r/^argus builds its FlowLog engines with Rust 1.88.0 or newer/
        assert message =~ "prebuilt engines are no help either"
      end
    end

    @tag :tmp_dir
    test "a tool too new for this system's glibc says which glibc it needs", %{tmp_dir: tmp} do
      tool = Path.join(tmp, "tool")

      # As the dynamic loader of a system with glibc 2.31 says it.
      File.write!(tool, """
      #!/bin/sh
      for v in 2.33 2.4 2.34 2.32; do
        echo "$0: /lib/libc.so.6: version \\`GLIBC_$v' not found (required by $0)" >&2
      done
      exit 1
      """)

      File.chmod!(tool, 0o755)

      assert {:error, detail} = Toolchain.runs(tool)
      assert detail == "it needs glibc 2.34 or newer, and this system's is older"

      message = Prebuilt.describe({:unrunnable, detail})
      assert message =~ "do not run on this machine (the bundle's tool: it needs glibc 2.34"
      refute message =~ "nix-ld"
    end

    @tag :tmp_dir
    test "a tool whose dynamic loader this system lacks names the loader", %{tmp_dir: tmp} do
      loader = "/nonexistent/ld-linux-aarch64.so.1"
      interp = loader <> <<0>>

      # The headers of a 64-bit ELF executable, as NixOS sees one linked for
      # other Linux distributions: a PT_INTERP naming a loader it does not have.
      elf =
        <<0x7F, "ELF", 2, 1, 1, 0::size(9)-unit(8), 2::little-16, 0xB7::little-16, 1::little-32,
          0::little-64, 64::little-64, 0::little-64, 0::little-32, 64::little-16, 56::little-16,
          1::little-16, 0::little-16, 0::little-16, 0::little-16>> <>
          <<3::little-32, 4::little-32, 120::little-64, 0::little-64, 0::little-64,
            byte_size(interp)::little-64, byte_size(interp)::little-64, 1::little-64>> <>
          interp

      tool = Path.join(tmp, "tool")
      File.write!(tool, elf)
      File.chmod!(tool, 0o755)

      assert Toolchain.runs(tool) ==
               {:error, "its dynamic loader, #{loader}, is not on this system"}
    end

    test "a failed download says what went wrong in words" do
      connect =
        {:failed_connect, [{:to_address, {~c"github.com", 443}}, {:inet, [:inet], :nxdomain}]}

      assert Prebuilt.describe({:download_failed, @url, connect}) ==
               "downloading #{@url} failed: cannot connect to github.com:443: " <>
                 "non-existing domain (nxdomain)"

      assert Prebuilt.describe({:download_failed, @url, {:http, 404}}) =~
               "failed: the server answered HTTP 404"

      assert Prebuilt.describe({:download_failed, @url, :no_ca_certificates}) =~
               "failed: this system has no CA certificates to check the server with"

      assert Prebuilt.describe({:download_failed, @url, {:weird, 1}}) =~
               "failed: {:weird, 1}"
    end
  end
end
