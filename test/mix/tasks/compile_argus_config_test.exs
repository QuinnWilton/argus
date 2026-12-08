defmodule Mix.Tasks.Compile.ArgusConfigTest do
  @moduledoc """
  The config surface, each scenario against its own fixture checkout
  (the `argus:` keyword is rendered into the fixture's mix.exs), in this
  module's peer (`Argus.Test.Peer`): the Mix project stack, the working
  directory and telemetry are VM-wide.
  """

  use ExUnit.Case, async: true
  @moduletag :project
  use Argus.Test.Peer

  alias Argus.Test.{Fixture, Peer}
  alias Roux.QueryLog

  @moduletag timeout: 300_000

  # The two analyses with findings on the fixture: the scenarios are
  # about what the config does to findings, not about the other solves.
  @quick [analyses: [:coupling, :mailbox]]

  setup_all do
    %{peer: Peer.start!()}
  end

  # Each scenario needs its own app atom: in_project caches project
  # config by app name, so a shared :depot would pin the first
  # scenario's argus: config for every later one.
  defp checkout!(config, app) do
    copy =
      Fixture.checkout!(
        Path.join(System.tmp_dir!(), "argus_cfg_#{app}"),
        Keyword.merge(@quick, config),
        app
      )

    {copy, app}
  end

  defp in_project(peer, {copy, app}, fun), do: Fixture.in_peer(peer, copy, app, fun)

  defp compile!, do: Fixture.compile!()

  defp codes(diagnostics) do
    for %{message: message} <- diagnostics,
        [_, code] <- [Regex.run(~r/^\[argus\.([a-z_]+)\]/, message)],
        do: code
  end

  describe "config" do
    @describetag :flowlog

    test "fail_on: :warning promotes findings to a build failure", %{peer: peer} do
      project = checkout!([fail_on: :warning], :depot_failon)

      in_project(peer, project, fn _log ->
        assert {:error, diagnostics} = compile!()
        assert Enum.any?(diagnostics, &(&1.compiler_name == "argus"))

        # A warm rerun fails identically — CI can't be fooled by a warm
        # checkout.
        assert {:error, _} = compile!()
      end)
    end

    test "severity overrides change the diagnostic and the status", %{peer: peer} do
      project = checkout!([severity: [mailbox: :error]], :depot_severity)

      in_project(peer, project, fn _log ->
        # The promoted finding is an :error, which trips the default
        # fail_on: :error.
        assert {:error, diagnostics} = compile!()

        unsafe = Enum.filter(diagnostics, &String.contains?(&1.message, "[argus.mailbox]"))

        assert length(unsafe) == 2
        assert Enum.all?(unsafe, &(&1.severity == :error))
      end)
    end

    test "file ignores suppress reports without suppressing facts", %{peer: peer} do
      project = checkout!([ignore: [files: ["lib/depot/application.ex"]]], :depot_ignfile)

      in_project(peer, project, fn _log ->
        {_status, diagnostics} = compile!()
        diags = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))

        # The coupling finding anchors in the ignored file: reports
        # suppressed. The mailbox findings (archive.ex) are
        # untouched. That the
        # coupling ROWS were computed at all is asserted by the unfiltered
        # runs in the main suite; here the ignored file's facts still
        # participated (the analyses ran over the full module set).
        assert codes(diags) == ["mailbox", "mailbox"]
      end)
    end

    test "finding ignores leave out one analysis's findings in a module or a function",
         %{peer: peer} do
      project =
        checkout!(
          [ignore: [findings: [{:mailbox, {Depot.Archive, :archive_async, 1}}]]],
          :depot_ignfn
        )

      in_project(peer, project, fn _log ->
        {_status, diagnostics} = compile!()
        diags = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))

        # archive_async/1's finding is left out, archive_sync/1's kept.
        assert codes(diags) |> Enum.sort() == ["coupling", "mailbox"]
        refute Enum.any?(diags, &(&1.message =~ "Async task never awaited"))
      end)

      project = checkout!([ignore: [findings: [{:mailbox, Depot.Archive}]]], :depot_ignmodf)

      in_project(peer, project, fn _log ->
        {_status, diagnostics} = compile!()
        assert codes(Enum.filter(diagnostics, &(&1.compiler_name == "argus"))) == ["coupling"]
      end)
    end

    test "a finding's frame says how to ignore it", %{peer: peer} do
      project = checkout!([], :depot_ignhint)

      in_project(peer, project, fn _log ->
        {_status, diagnostics} = compile!()
        diags = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))
        async = Enum.find(diags, &(&1.message =~ "Async task never awaited"))

        assert async.details =~
                 "to ignore it, add {:mailbox, {Depot.Archive, :archive_async, 1}} to " <>
                   "argus's ignore: [findings: [...]]"
      end)
    end

    test "an ignore entry that leaves nothing out is a warning", %{peer: peer} do
      project =
        checkout!([ignore: [findings: [{:mailbox, {Depot.Archive, :gone, 0}}]]], :depot_ignstale)

      in_project(peer, project, fn _log ->
        {_status, diagnostics} = compile!()
        diags = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))

        # The entry names a function no finding is reported in: both
        # archive findings stay, and the entry is a warning of its own.
        assert [stale] = Enum.filter(diags, &(&1.message =~ "left nothing out"))
        assert stale.severity == :warning
        assert stale.message =~ "{:mailbox, {Depot.Archive, :gone, 0}}"
        assert Enum.count(diags, &(&1.message =~ "[argus.mailbox]")) == 2
      end)
    end

    test "module ignores keep the module out of analysis entirely", %{peer: peer} do
      project = checkout!([ignore: [modules: [~r/Archive/]]], :depot_ignmod)

      in_project(peer, project, fn log ->
        {_status, diagnostics} = compile!()
        diags = Enum.filter(diagnostics, &(&1.compiler_name == "argus"))

        # No Archive extraction, so no task findings; the coupling
        # (Sonar's registration with Notifier, at Application's tree) is
        # unaffected.
        refute Depot.Archive in QueryLog.executions(log, :module_extraction)
        assert codes(diags) == ["coupling"]
      end)
    end

    @tag flowlog: false
    test "invalid config aborts the compile with the valid options", %{peer: peer} do
      project = checkout!([analyses: [:nonsense]], :depot_badcfg)

      in_project(peer, project, fn _log ->
        assert_raise Argus.ConfigError, ~r/unknown analyses \[:nonsense\]/, fn -> compile!() end
      end)
    end

    # `mix argus` compiles first, so in a project that lists the
    # compiler the compile is where a wrong configuration is met: the
    # task ends with the status it has for one all the same.
    @tag flowlog: false
    test "mix argus ends with status 2 for it, as where the compiler is not listed",
         %{peer: peer} do
      project = checkout!([fail_onn: :warning], :depot_badkey)

      in_project(peer, project, fn _log ->
        {status, stderr} =
          ExUnit.CaptureIO.with_io(:stderr, fn -> catch_exit(Mix.Task.rerun("argus", [])) end)

        assert status == {:shutdown, 2}
        assert stderr =~ "argus: unknown key :fail_onn"
        assert stderr =~ "did you mean :fail_on?"
      end)
    end
  end
end
