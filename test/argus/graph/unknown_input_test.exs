defmodule Argus.Graph.UnknownInputTest do
  @moduledoc """
  A program that reads an input nobody writes fails loudly, however it
  is solved: on the query graph and over a facts directory it is the
  same `Argus.MissingRelationError`, naming the relation.

  Such an input is neither a relation of `Argus.Schema`, which the
  facts hold, nor one a stage publishes (`Argus.Staged`): a staged
  relation whose stage forgot to write it, or a name misspelled. The
  query graph used to hand the engine an empty file for it, and every
  rule reading it derived nothing, without a word. A relation of the
  schema that the program's modules have no rows for is still the empty
  relation it is.
  """

  use ExUnit.Case, async: true

  alias Argus.Analysis
  alias Argus.Graph.Relations
  alias Argus.Test.Files

  @moduletag :flowlog
  @moduletag :tmp_dir

  @modules [Argus.Test.Fixtures.PidFlow.Hub, Argus.Test.Fixtures.PidFlow.Listener]

  defp program!(tmp, name, body) do
    path = Path.join(tmp, name)
    File.write!(path, ~s(.include "#{Argus.Dl.path("clientlib/imports.dl")}"\n) <> body)
    path
  end

  setup %{tmp_dir: tmp} do
    unknown =
      program!(tmp, "unknown.dl", """
      .decl call_edg(caller: symbol, callee: symbol) mutable
      .input call_edg

      .decl out(caller: symbol)
      .output out
      out(f) :- function_def(f, _, _, _, _), call_edg(f, _).
      """)

    # `ets_new` is a relation of the schema, and these modules make no table.
    empty =
      program!(tmp, "empty.dl", """
      .decl out(caller: symbol)
      .output out
      out(f) :- call_edge(f, _), ets_new(_, f, _).

      .decl seen(caller: symbol)
      .output seen
      seen(f) :- call_edge(f, _).
      """)

    # A store of its own: nothing here is found from another test.
    %{unknown: unknown, empty: empty, store: Path.join(tmp, "store")}
  end

  test "on the query graph, an input nobody writes is a missing relation", ctx do
    assert {:error, %Argus.MissingRelationError{} = error} =
             Argus.analyze(@modules, {:custom, ctx.unknown}, store: ctx.store)

    assert error.relation == "call_edg"
    assert error.path == "call_edg.facts"
    assert error.reason == :unwritten

    assert Exception.message(error) =~
             "the call_edg relation (call_edg.facts) is an input nothing writes"
  end

  test "over a facts directory, it is the same error", ctx do
    {:ok, dir} = Analysis.extract_facts(@modules, [:mailbox], store: ctx.store)

    try do
      assert {:error, %Argus.MissingRelationError{} = error} =
               Analysis.run_rules(dir, {:custom, ctx.unknown})

      assert error.relation == "call_edg"
      assert Path.basename(error.path) == "call_edg.facts"
      assert error.reason == :enoent
    after
      Files.rm_rf!(Path.dirname(dir))
    end
  end

  test "a relation of the schema with no rows is still an empty relation, on both", ctx do
    assert {:ok, %{"out" => [], "seen" => [_ | _] = seen}} =
             Argus.analyze(@modules, {:custom, ctx.empty}, store: ctx.store)

    {:ok, dir} = Analysis.extract_facts(@modules, [{:custom, ctx.empty}], store: ctx.store)

    try do
      assert {:ok, %{"out" => [], "seen" => ^seen}} =
               Analysis.run_rules(dir, {:custom, ctx.empty})
    after
      Files.rm_rf!(Path.dirname(dir))
    end
  end

  test "the graph answers no digest for a relation the schema does not have", ctx do
    db = Argus.Test.Graph.new_db(%{}, store: Roux.Blob.open!(ctx.store))

    try do
      assert Relations.relation(db, {:test, :ets_new}) == "empty"

      assert_raise ArgumentError, ~r/:call_edg is not a relation of Argus.Schema/, fn ->
        Relations.relation(db, {:test, :call_edg})
      end
    after
      Roux.Database.shutdown(db)
    end
  end
end
