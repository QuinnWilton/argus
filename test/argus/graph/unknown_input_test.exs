defmodule Argus.Graph.UnknownInputTest.Unknown do
  @moduledoc "A program that reads an input nobody writes, `call_edg`."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  relation call_edg(caller: func_id, callee: func_id), mode: :mutable
  input call_edg

  relation out(caller: func_id)
  output out

  rule out(f) do
    function_def(func: f)
    call_edg(caller: f)
  end
end

defmodule Argus.Graph.UnknownInputTest.Empty do
  @moduledoc "A program that reads a relation of the schema its modules have no rows for."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  relation out(caller: func_id)
  output out

  rule out(f) do
    call_edge(caller: f)
    ets_new(func: f)
  end

  relation seen(caller: func_id)
  output seen
  rule seen(f), do: call_edge(caller: f)
end

defmodule Argus.Graph.UnknownInputTest.Lines do
  @moduledoc "A program that reads `line_info`, which the graph hands to no solve."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  relation line_of(at: instr_id, line: number)
  output line_of

  rule line_of(at, line), do: line_info(at, line)
end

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

  `line_info` is the one relation of the schema the graph hands to no
  solve (an edit that only moves lines solves nothing), and a program
  that reads it there is refused the same way, not solved over no rows.
  """

  use ExUnit.Case, async: true

  alias Argus.Analysis
  alias Argus.Graph.Relations
  alias Argus.Test.Files
  alias Argus.Test.Rules

  @moduletag :flowlog
  @moduletag :tmp_dir

  @modules [Argus.Test.Fixtures.PidFlow.Hub, Argus.Test.Fixtures.PidFlow.Listener]

  setup %{tmp_dir: tmp} do
    unknown = Rules.write!(__MODULE__.Unknown, Path.join(tmp, "unknown.dl"))

    # `ets_new` is a relation of the schema, and these modules make no table.
    empty = Rules.write!(__MODULE__.Empty, Path.join(tmp, "empty.dl"))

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

  test "line_info, which the graph hands to no solve, is refused by name there", ctx do
    assert Relations.left_out() == [:line_info]
    rules = {:rules, __MODULE__.Lines}

    assert {:error, %Argus.MissingRelationError{} = error} =
             Argus.analyze(@modules, rules, store: ctx.store)

    assert error.relation == "line_info"
    assert error.reason == :left_out
    assert Exception.message(error) =~ "is handed to no solve on the query graph"
    assert Exception.message(error) =~ "Argus.locate/3"

    # A facts directory holds its file, and a solve over one reads it.
    {:ok, dir} = Analysis.extract_facts(@modules, [rules], store: ctx.store)

    try do
      assert {:ok, %{"line_of" => [_ | _]}} = Analysis.run_rules(dir, rules)
    after
      Files.rm_rf!(Path.dirname(dir))
    end
  end

  test "every other relation the modules have rows for is handed to a solve", ctx do
    # The rows as extraction writes them, every extractor's, the
    # imprecision trace among them as the graph always writes it.
    {:ok, facts} =
      Argus.Pipeline.extract(@modules,
        extractors: Argus.Graph.Extraction.extractors(),
        trace_imprecision: true
      )

    extracted =
      for {relation, [_ | _]} <- facts,
          relation in Argus.Schema.names(),
          relation not in Argus.Schema.in_process_only(),
          relation not in Relations.left_out(),
          into: MapSet.new(),
          do: Atom.to_string(relation)

    assert MapSet.member?(extracted, "function_def")
    assert [_ | _] = facts.line_info

    assert {:ok, %{"nonempty" => rows}} =
             Argus.analyze(@modules, {:rules, Argus.Test.EveryRelation}, store: ctx.store)

    assert MapSet.new(rows, fn [relation] -> relation end) == extracted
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
