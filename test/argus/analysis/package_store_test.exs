defmodule Argus.Analysis.PackageStoreTest do
  @moduledoc """
  A run that names its store keeps to it: nothing it writes, a rule
  module's program among it, lands in the default store, and nothing is
  read from there.

  Each test runs in a VM of its own whose default store is a directory
  nothing else uses, with every file call of the VM watched
  (`Argus.Test.Watch`).
  """

  use ExUnit.Case, async: true
  use Argus.Test.Peer

  alias Argus.Analysis.Catalog
  alias Argus.Test.Fixtures.PidFlow
  alias Argus.Test.Package
  alias Argus.Test.Peer
  alias Argus.Test.Projects
  alias Argus.Test.Watch

  @moduletag :flowlog
  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  @modules [PidFlow.Hub, PidFlow.Listener]

  # Runs `fun` (which is handed nothing, and names `store` itself) in a
  # peer, watched: the calls that named the peer's default store, the
  # one made here to see that the watch sees, and the default's root.
  defp watched(fun) do
    peer = Peer.start!(store: :own)

    Peer.run(peer, fn ->
      default = Argus.Graph.store_root()
      control = Path.join(default, "control")

      {result, calls, _seen} =
        Watch.under(default, fn ->
          result = fun.()
          _ = File.stat(control)
          result
        end)

      {seen, escaped} = Enum.split_with(calls, &Watch.names?(&1, control))
      %{result: result, escaped: escaped, control: seen, default: default}
    end)
  end

  defp programs(store), do: Path.wildcard(Path.join([store, "dl", "rules", "*", "*.dl"]))

  test "the library's entries write a rule module's program under the store they name", %{
    tmp_dir: dir
  } do
    store = Path.join(dir, "store")
    modules = @modules

    watched =
      watched(fn ->
        {:ok, rows} =
          Argus.analyze(modules, {:rules, Package.Rules},
            inputs: %{at_least: [[2]]},
            store: store
          )

        {:ok, found} =
          Argus.run_analyses(modules, analyses: [:structure, Package.Shapes], store: store)

        {:ok, _rows} = Argus.analyze(modules, Package.Shapes, store: store)
        {:ok, placed} = Argus.locate(modules, found.findings, store: store)

        {:ok, facts} =
          Argus.Analysis.extract_facts(modules, [{:rules, Package.Rules}], store: store)

        solved =
          Argus.Analysis.run_rules(facts, {:rules, Package.Rules},
            inputs: %{at_least: [[2]]},
            store: store
          )

        File.rm_rf!(Path.dirname(facts))
        %{rows: rows, found: found, placed: length(placed), solved: solved}
      end)

    assert [_ | _] = watched.control
    assert watched.escaped == []
    refute File.exists?(watched.default)

    %{rows: rows, found: found, solved: solved} = watched.result
    assert [_ | _] = rows["shape"]
    assert solved == {:ok, rows}
    assert found.degraded == []
    assert Enum.any?(found.findings, &(&1.analysis == :shapes))
    assert watched.result.placed == length(found.findings)

    # The module as three programs (with each option's rows, and with
    # none for the facts directory), all here.
    assert [_, _, _] = programs(store)
  end

  test "a run without a cache writes its program in the store it removes", %{tmp_dir: _dir} do
    peer = Peer.start!(store: :own, env: [{"ARGUS_NO_CACHE", "1"}])
    modules = @modules

    {default, tmp, found} =
      Peer.run(peer, fn ->
        {:ok, found} = Argus.run_analyses(modules, analyses: [Package.Shapes])
        {Argus.Graph.store_root(), System.tmp_dir!(), found}
      end)

    assert Enum.any?(found.findings, &(&1.analysis == :shapes))
    refute File.exists?(default)
    assert Path.wildcard(Path.join(tmp, "roux-blob-*")) == []
  end

  test "a solve over a facts directory without a cache keeps no program", %{tmp_dir: _dir} do
    peer = Peer.start!(store: :own, env: [{"ARGUS_NO_CACHE", "1"}])
    modules = @modules

    {default, tmp, solved, read} =
      Peer.run(peer, fn ->
        rules = {:rules, Package.Rules}
        {:ok, facts} = Argus.Analysis.extract_facts(modules, [rules])

        # Neither call names a store: the program each writes is in a
        # temporary one, gone when it returns.
        solved = Argus.Analysis.run_rules(facts, rules, inputs: %{at_least: [[2]]})
        read = Argus.Analysis.input_relations(rules)
        File.rm_rf!(Path.dirname(facts))
        {Argus.Graph.store_root(), System.tmp_dir!(), solved, read}
      end)

    assert {:ok, %{"shape" => [_ | _]}} = solved
    assert {:ok, [_ | _]} = read
    refute File.exists?(default)
    assert Path.wildcard(Path.join(tmp, "roux-blob-*")) == []
  end

  test "a program written without a cache and without a store is not in the default store",
       %{tmp_dir: _dir} do
    peer = Peer.start!(store: :own, env: [{"ARGUS_NO_CACHE", "1"}])

    {default, path, again, text?} =
      Peer.run(peer, fn ->
        rules = {:rules, Package.Rules}
        {:ok, {:custom, path}} = Catalog.written(rules)
        {:ok, again} = Catalog.rules_path(rules)
        {Argus.Graph.store_root(), path, again, File.regular?(path)}
      end)

    # Still a file its caller can read, and the same one each time.
    assert text?
    assert again == path
    refute File.exists?(default)
    refute String.starts_with?(path, default <> "/")
  end

  test "extract_facts/3 leaves no directory behind when a step of it fails", %{tmp_dir: _dir} do
    # A store of its own, so that every solve runs, against a deadline
    # none can meet.
    peer = Peer.start!(store: :own)
    modules = @modules

    {result, left} =
      Peer.run(peer, fn ->
        result = Argus.Analysis.extract_facts(modules, [:failure], timeout: 1)
        {result, Path.wildcard(Path.join(System.tmp_dir!(), "argus_[0-9]*"))}
      end)

    assert {:error, _reason} = result
    assert left == []
  end

  test "the driver keeps nothing of a run without a cache: no manifest, no store",
       %{tmp_dir: dir} do
    root = Projects.synthesize!(:rebar3_app, Path.join(dir, "uncached"))
    peer = Peer.start!(store: :own, env: [{"ARGUS_NO_CACHE", "1"}])

    {statuses, changed?, manifest, default, tmp} =
      Peer.run(peer, fn ->
        {:ok, project} = Argus.Project.load(:rebar3, root)
        config = Argus.Config.load(analyses: [:failure], store: "kept/store")
        result = Argus.Driver.run(config, project: project)

        {Map.new(result.located, fn {name, {status, _}} -> {name, status} end), result.changed?,
         Argus.Driver.manifest_file(project), Argus.Graph.store_root(), System.tmp_dir!()}
      end)

    assert statuses == %{failure: :ok}
    assert changed?
    # A manifest would name entries of a store the run removed.
    refute File.exists?(manifest)
    refute File.exists?(Path.join(root, "kept/store"))
    refute File.exists?(default)
    assert Path.wildcard(Path.join(tmp, "roux-blob-*")) == []
  end

  test "the driver keeps a project's run in the store its configuration names", %{tmp_dir: dir} do
    root = Projects.synthesize!(:rebar3_app, Path.join(dir, "app"))

    watched =
      watched(fn ->
        {:ok, project} = Argus.Project.load(:rebar3, root)
        config = Argus.Config.load(analyses: [:failure, Package.Shapes], store: "kept/store")
        result = Argus.Driver.run(config, project: project)
        Map.new(result.located, fn {name, {status, _}} -> {name, status} end)
      end)

    assert [_ | _] = watched.control
    assert watched.escaped == []
    refute File.exists?(watched.default)
    assert watched.result == %{failure: :ok, shapes: :ok}

    # Relative to the project, and the program with it.
    assert [_] = programs(Path.join(root, "kept/store"))
  end

  test "a store is a directory's path" do
    assert Argus.Config.load(store: "s").store == "s"
    assert Argus.Config.load([store: ~c"s"], {:file, "argus.config"}).store == "s"
    assert Argus.Config.load([]).store == nil

    assert_raise Argus.ConfigError, ~r/store must be a directory's path/, fn ->
      Argus.Config.load(store: :here)
    end
  end
end
