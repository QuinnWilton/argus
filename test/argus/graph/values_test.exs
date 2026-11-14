defmodule Argus.Graph.ValuesTest do
  @moduledoc """
  A program that holds union values, through the query graph: its ids
  read back as values, and a solve that found two values under one id
  failed before a row of it is read (`Argus.FlowLog.Values`).
  """

  use ExUnit.Case, async: true

  alias Argus.FlowLog.Values

  @moduletag :flowlog
  @moduletag :tmp_dir
  @modules [Argus.Test.Fixtures.PidFlow.Hub, Argus.Test.Fixtures.PidFlow.Listener]

  defmodule Callees do
    use Herbrand.Rules

    include Argus.Rules.Base

    type callee :: known(mod: symbol, name: symbol, arity: number) | erlang(name: symbol)

    relation named_callee(caller: func_id, callee: callee)
    output named_callee

    rule named_callee(f, {:erlang, n}), do: remote_call(caller: f, mod: ":erlang", func: n)

    rule named_callee(f, {:known, m, n, a}) do
      remote_call(caller: f, mod: m, func: n, arity: a)
      m != ":erlang"
    end

    relation erlang_caller(caller: func_id)
    output erlang_caller

    rule erlang_caller(f), do: named_callee(f, {:erlang, _})
  end

  setup %{tmp_dir: dir} do
    # A store of its own: the solves run, never found from another test.
    %{dir: dir, store: Path.join(dir, "store")}
  end

  defp write!(dir, name, opts \\ []) do
    {:ok, path} =
      Argus.FlowLog.write(Herbrand.Link.trace!(Callees), Path.join(dir, name <> ".dl"), opts)

    path
  end

  defp remote_calls do
    {:ok, facts} = Argus.Pipeline.extract(@modules, extractors: [])
    Map.get(facts, :remote_call, [])
  end

  test "an output's ids are read back as values, and the lowering's relations are not answered",
       %{dir: dir, store: store} do
    path = write!(dir, "callees")
    assert File.regular?(Values.sidecar(path))

    assert {:ok, results} = Argus.analyze(@modules, {:custom, path}, store: store)

    expected =
      for [_id, caller, mod, func, arity] <- remote_calls(), uniq: true do
        if mod == ":erlang",
          do: [caller, {:erlang, func}],
          else: [caller, {:known, mod, func, String.to_integer(arity)}]
      end

    assert expected != []
    assert Enum.sort(results["named_callee"]) == Enum.sort(expected)

    assert Enum.sort(results["erlang_caller"]) ==
             Enum.sort(for [caller, {:erlang, _}] <- expected, uniq: true, do: [caller])

    assert Map.keys(results) |> Enum.sort() == ["erlang_caller", "named_callee"]
  end

  test "a facts directory's solve answers the same values, and refuses the same collision",
       %{dir: dir, store: store} do
    path = write!(dir, "callees")
    {:ok, on_graph} = Argus.analyze(@modules, {:custom, path}, store: store)
    {:ok, facts} = Argus.Analysis.extract_facts(@modules, [{:custom, path}], store: store)

    try do
      assert {:ok, over_facts} = Argus.Analysis.run_rules(facts, {:custom, path})

      assert Map.new(over_facts, fn {name, rows} -> {name, Enum.sort(rows)} end) ==
               Map.new(on_graph, fn {name, rows} -> {name, Enum.sort(rows)} end)

      narrow = write!(dir, "narrow", values: [bits: 1])

      assert {:error, {:value_collision, "callee", {0, 1}}} =
               Argus.Analysis.run_rules(facts, {:custom, narrow})
    after
      Argus.Test.Files.rm_rf!(Path.dirname(facts))
    end
  end

  test "a solve that gave two values one id fails, naming the type and how its ids were made",
       %{dir: dir, store: store} do
    path = write!(dir, "narrow", values: [bits: 1])

    assert {:error, {:value_collision, "callee", {0, 1}} = reason} =
             Argus.analyze(@modules, {:custom, path}, store: store)

    assert Argus.FlowLog.describe_error(reason) =~ "another salt"
  end

  test "a program with no union has no sidecar, and one written over a program that had one removes it",
       %{dir: dir} do
    path = write!(dir, "callees")
    sidecar = Values.sidecar(path)

    assert {:ok, %{collision: "herbrand__collision", salt: 0, bits: 64}} = Values.read(path)

    {:ok, ^path} = Argus.FlowLog.write(Herbrand.Link.trace!(Argus.Rules.Stage0), path)
    refute File.exists?(sidecar)
    assert Values.read(path) == :none

    File.write!(sidecar, "not a boundary")
    assert {:error, {:unreadable_values, ^sidecar, :malformed}} = Values.read(path)
  end

  test "the shipped tree's programs hold no union, and none has a sidecar" do
    for {path, _content} <- Argus.Rules.tree(), do: assert(Path.extname(path) == ".dl")
  end
end
