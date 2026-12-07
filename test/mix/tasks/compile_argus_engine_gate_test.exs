defmodule Mix.Tasks.Compile.ArgusEngineGateTest do
  @moduledoc """
  The engine gate: a machine without Rust, one whose build of the
  engines fails, a failed solve and a failed stage 0, each against its
  own fixture checkout, in this module's peer
  (`Argus.Test.Peer`): `ARGUS_CARGO` and `ARGUS_FLOWLOG_DIR` are VM-wide,
  and here they move.
  """

  use ExUnit.Case, async: true
  @moduletag :project
  use Argus.Test.Peer

  alias Argus.Test.{Fixture, Peer}
  alias Roux.Lang.Manifest
  alias Roux.QueryLog

  @moduletag timeout: 300_000

  # The two analyses with findings on the fixture; both read stage 0.
  @quick [analyses: [:coupling, :mailbox]]

  # A store of the peer's own: a solve kept by another test would not
  # run the failing solver at all.
  setup_all do
    %{peer: Peer.start!(store: :own)}
  end

  # Each scenario needs its own app atom: in_project caches project
  # config by app name.
  defp checkout!(config, app) do
    copy =
      Fixture.checkout!(
        Path.join(System.tmp_dir!(), "argus_gate_#{app}"),
        Keyword.merge(@quick, config),
        app
      )

    {copy, app}
  end

  # Each scenario with a blob store of its own, for all its runs: the
  # same fixture's solves, kept by another scenario's run, would not run
  # the failing solver at all.
  defp in_project(peer, {copy, app}, fun) do
    Fixture.in_peer(peer, copy, app, fn log ->
      store = System.get_env("ARGUS_CACHE_DIR")
      System.put_env("ARGUS_CACHE_DIR", Path.join(copy, ".store"))

      try do
        fun.(log)
      after
        System.put_env("ARGUS_CACHE_DIR", store)
      end
    end)
  end

  defp compile!, do: Fixture.compile!()

  defp codes(diagnostics) do
    for %{message: message} <- diagnostics,
        [_, code] <- [Regex.run(~r/^\[argus\.([a-z_]+)\]/, message)],
        do: code
  end

  describe "engine gate" do
    @describetag :flowlog

    defp env(name, value, fun) do
      original = System.get_env(name)
      System.put_env(name, value)

      try do
        fun.()
      after
        if original, do: System.put_env(name, original), else: System.delete_env(name)
      end
    end

    # A cargo that is not there, and no release's bundle to stand in for
    # it: argus cannot build an engine, nor run one (`ARGUS_CARGO`, when
    # set, is the only cargo it uses).
    defp without_rust(fun) do
      env("ARGUS_CARGO", "/nonexistent/cargo", fn ->
        env("ARGUS_FLOWLOG_PREBUILT", "0", fun)
      end)
    end

    defp with_failing_engine(program, fun), do: Argus.Test.FailingEngine.with(program, fun)

    defp manifest_entries do
      {:ok, manifest} = Manifest.load(Argus.Driver.manifest_file())
      Manifest.memo_entries(manifest, Argus.Store.default())
    end

    # An entry kept by digest in another store reads as missing here: no
    # error is, being transient.
    defp manifest_errors do
      for {key, %{value: {:error, _}}} <- manifest_entries(), do: key
    end

    test "a failed solve degrades once and is never replayed", %{peer: peer} do
      project = checkout!([], :depot_badsolve)

      in_project(peer, project, fn log ->
        with_failing_engine("analyses/mailbox.dl", fn ->
          # An analysis that said nothing fails the build: a build that
          # passed would say it found nothing.
          {:error, diagnostics} = compile!()
          diags = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))

          assert [degraded] = Enum.filter(diags, &(&1.message =~ "degraded"))
          assert degraded.message =~ "the mailbox analysis degraded"
          assert degraded.severity == :error
          assert codes(diags) == ["coupling"]

          # `mix argus` reports the same and ends as the escript does.
          {status, report} = mix_argus()

          assert status == {:shutdown, 3}
          assert report =~ "the mailbox analysis degraded"
        end)

        # The failure never reached the manifest...
        assert manifest_errors() == []

        # ...so the next run, with nothing edited and a working engine,
        # solves the analysis again instead of replaying the failure.
        QueryLog.reset(log)
        {_status, diagnostics} = compile!()
        diags = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))

        assert Enum.sort(codes(diags)) == ["coupling", "mailbox", "mailbox"]

        assert QueryLog.executions(log, :solve) == [{:project, :mailbox}]
        assert QueryLog.executions(log, :extraction_pack) == []

        # And that success is persisted: a third run is a noop.
        QueryLog.reset(log)
        assert {:noop, _} = compile!()
        assert QueryLog.executions(log, :solve) == []
      end)
    end

    test "a failed stage 0 degrades the analyses that read it, and heals", %{peer: peer} do
      project = checkout!([], :depot_badstage0)

      in_project(peer, project, fn log ->
        with_failing_engine("stage0.dl", fn ->
          {:error, diagnostics} = compile!()
          diags = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))

          # Every analysis reading the call graph degrades with the
          # stage's own reason, as a batch run's does.
          degraded = Enum.filter(diags, &(&1.message =~ "degraded"))
          assert length(degraded) == 2
          assert Enum.all?(degraded, &(&1.message =~ "injected failure"))
        end)

        assert manifest_errors() == []

        QueryLog.reset(log)
        {_status, diagnostics} = compile!()
        diags = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))
        assert length(diags) == 3
        assert {:project, :stage0} in QueryLog.executions(log, :stage)
      end)
    end

    # A Rust whose build of the toolchain fails as it does on a machine
    # that cannot fetch FlowLog: Cargo's first line names what the fetch
    # was for, and the last `Caused by:` what went wrong.
    defp with_failing_build(dir, fun) do
      bin = Path.join(dir, "bin")
      runs = Path.join(dir, "cargo-runs")
      File.mkdir_p!(bin)

      File.write!(Path.join(bin, "cargo"), """
      #!/bin/sh
      echo run >> "#{runs}"
      echo "error: failed to get \\`flowlog-build\\` as a dependency of package \\`argus_flowlog_tool\\`"
      echo
      echo "Caused by:"
      echo "  failed to load source for dependency \\`flowlog-build\\`"
      echo
      echo "Caused by:"
      echo "  revision b2e9e6f2 not found"
      exit 101
      """)

      File.write!(Path.join(bin, "rustc"), "#!/bin/sh\necho 'release: 1.90.0'\n")
      for exe <- ~w(cargo rustc), do: File.chmod!(Path.join(bin, exe), 0o755)

      env("ARGUS_FLOWLOG_DIR", Path.join(dir, "flowlog"), fn ->
        env("ARGUS_CARGO", Path.join(bin, "cargo"), fn ->
          env("ARGUS_FLOWLOG_PREBUILT", "0", fn -> fun.(runs) end)
        end)
      end)
    end

    defp mix_argus do
      Mix.Task.clear()

      ExUnit.CaptureIO.with_io(:stderr, fn ->
        ExUnit.CaptureIO.capture_io(fn ->
          send(self(), {:exit, catch_exit(Mix.Task.rerun("argus", []))})
        end)

        receive do
          {:exit, status} -> status
        end
      end)
    end

    # However the machine comes to have no engine, the build is not what
    # is broken: one warning, whatever `fail_on` is, and the build passes.
    for {name, fail_on} <- [default: :error, strict: :warning] do
      @tag flowlog: false
      test "an engine that cannot be built is one warning and the build passes (#{name})",
           %{peer: peer} do
        {copy, _app} =
          project = checkout!([fail_on: unquote(fail_on)], :"depot_nobuild_#{unquote(name)}")

        in_project(peer, project, fn _log ->
          with_failing_build(Path.join(copy, ".rust"), fn runs ->
            assert {status, diagnostics} = compile!()
            assert status in [:ok, :noop]

            assert [notice] = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))
            assert notice.severity == :warning
            assert notice.message =~ "argus ran no analysis: this machine has no FlowLog engine"
            assert notice.message =~ "building the FlowLog toolchain failed"
            # The cause, and not only what Cargo was fetching it for.
            assert notice.message =~ "caused by: revision b2e9e6f2 not found"
            assert notice.message =~ "engine: :require"
            refute notice.message =~ "degraded"

            # The next compile says the same, and does not build again.
            assert {status, diagnostics} = compile!()
            assert status in [:ok, :noop]
            assert [_one] = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))
            assert File.read!(runs) == "run\n"

            # A run asked for the findings has none to give: it says why,
            # once, and ends as a run that could not report does.
            {status, report} = mix_argus()
            assert status == {:shutdown, 3}
            assert [_once] = Regex.scan(~r/building the FlowLog toolchain failed/, report)
            assert report =~ "caused by: revision b2e9e6f2 not found"
            assert report =~ "incomplete"
            refute report =~ "engine: :require"
          end)
        end)
      end
    end

    @tag flowlog: false
    test "a machine without Rust is one warning and the build passes", %{peer: peer} do
      project = checkout!([fail_on: :warning], :depot_norust)

      in_project(peer, project, fn _log ->
        without_rust(fn ->
          assert {status, diagnostics} = compile!()
          assert status in [:ok, :noop]

          assert [notice] = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))
          assert notice.severity == :warning
          assert notice.message =~ "https://rustup.rs"
        end)
      end)
    end

    @tag flowlog: false
    test "engine: :require makes a machine without Rust an error", %{peer: peer} do
      project = checkout!([engine: :require], :depot_require)

      in_project(peer, project, fn _log ->
        without_rust(fn ->
          assert {:error, diagnostics} = compile!()

          [notice] = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))
          assert notice.severity == :error
          assert notice.message =~ "engine: :require"
        end)
      end)
    end
  end
end
