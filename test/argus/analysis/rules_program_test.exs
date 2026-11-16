defmodule Argus.Analysis.RulesProgramTest.Exported do
  @moduledoc "A caller's program over argus's library: the exported functions that make a call."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  relation exported_caller(func: func_id, callee: func_id)
  output exported_caller

  rule exported_caller(f, g) do
    function_def(func: f, exported: 1)
    call_edge(f, g)
  end
end

defmodule Argus.Analysis.RulesProgramTest.ExportedAgain do
  @moduledoc "The same program as `Exported`, under another module's name."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  relation exported_caller(func: func_id, callee: func_id)
  output exported_caller

  rule exported_caller(f, g) do
    function_def(func: f, exported: 1)
    call_edge(f, g)
  end
end

defmodule Argus.Analysis.RulesProgramTest.Unused do
  @moduledoc "The program `Argus.Analysis`'s documentation shows, as it shows it."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  relation unused_function(func: func_id)
  output unused_function

  rule unused_function(f) do
    function_def(func: f, exported: 0)
    not call_edge(_, f)
  end
end

defmodule Argus.Analysis.RulesProgramTest.Named do
  @moduledoc "A program with options of its own: the functions of an arity, but for some names."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  relation of_arity(arity: number), mode: :mutable
  input of_arity
  relation skipped(name: symbol), mode: :mutable
  input skipped

  relation named(name: symbol)
  output named

  rule named(name) do
    function_def(name: name, arity: arity)
    of_arity(arity)
    not skipped(name)
  end
end

defmodule Argus.Analysis.RulesProgramTest do
  @moduledoc """
  A rule module as a custom program (`{:rules, module}`): written once
  under the store as the file the graph reads, and answered as that
  file is wherever a program is named.
  """

  use ExUnit.Case, async: true

  alias Argus.Analysis
  alias Argus.Analysis.Catalog
  alias Argus.Test.Files
  alias Argus.Test.Fixtures.PidFlow

  @moduletag :flowlog
  @moduletag :tmp_dir

  @modules [PidFlow.Hub, PidFlow.Listener]
  @rules {:rules, __MODULE__.Exported}

  test "is the program its module links to, wherever a program is named", %{tmp_dir: dir} do
    path = Argus.Test.Rules.write!(__MODULE__.Exported, Path.join(dir, "exported.dl"))

    assert {:ok, %{"exported_caller" => [_ | _] = rows}} = Argus.analyze(@modules, @rules)
    assert Argus.analyze(@modules, {:custom, path}) == {:ok, %{"exported_caller" => rows}}

    # Over a facts directory made for it, and the relations it reads.
    assert {:ok, facts} = Analysis.extract_facts(@modules, [@rules])
    on_exit(fn -> Files.rm_rf!(Path.dirname(facts)) end)
    assert Analysis.run_rules(facts, @rules) == {:ok, %{"exported_caller" => rows}}
    assert {:ok, inputs} = Analysis.input_relations(@rules)
    assert "function_def" in inputs and "call_edge" in inputs

    assert Analysis.filter_to_outputs(%{"exported_caller" => rows}, @rules) ==
             %{"exported_caller" => rows}
  end

  test "is written once, under the store, in a directory its text names" do
    assert {:ok, {:custom, path}} = Catalog.written(@rules)
    assert Catalog.written(@rules) == {:ok, {:custom, path}}
    assert Catalog.rules_path(@rules) == {:ok, path}

    assert Path.basename(path) == "exported.dl"
    assert String.starts_with?(path, Path.join([Argus.Graph.store_root(), "dl", "rules"]) <> "/")
    # The program whole: it includes nothing.
    refute File.read!(path) =~ ".include"
    # Nothing is left of the writing.
    assert path |> Path.dirname() |> Path.dirname() |> File.ls!() |> Enum.filter(&(&1 =~ ~r/^\./)) ==
             []

    # A built-in and a program's file are named as they are.
    assert Catalog.written(:mailbox) == {:ok, :mailbox}
    assert Catalog.written({:custom, "x.dl"}) == {:ok, {:custom, "x.dl"}}
    assert Catalog.written_each([:mailbox, @rules]) == {:ok, [:mailbox, {:custom, path}]}
  end

  test "two modules of the same program are each written, in the one directory" do
    assert {:ok, {:custom, path}} = Catalog.written(@rules)
    assert {:ok, {:custom, again}} = Catalog.written({:rules, __MODULE__.ExportedAgain})

    assert Path.dirname(again) == Path.dirname(path)
    assert Path.basename(again) == "exported_again.dl"
    assert File.read!(again) == File.read!(path)

    assert {:ok, %{"exported_caller" => [_ | _] = rows}} = Argus.analyze(@modules, @rules)

    assert Argus.analyze(@modules, {:rules, __MODULE__.ExportedAgain}) ==
             {:ok, %{"exported_caller" => rows}}
  end

  test "the program the documentation shows runs as shown" do
    assert {:ok, %{"unused_function" => rows}} =
             Argus.Analysis.run(@modules, {:rules, __MODULE__.Unused})

    {:ok, facts} = Argus.Pipeline.extract(@modules, extractors: [])
    private = for [func, _mod, _name, _arity, "0"] <- facts.function_def, do: func
    # Every answer is a function no module exports.
    assert Enum.all?(rows, fn [func] -> func in private end)
  end

  describe "inputs:" do
    @named {:rules, __MODULE__.Named}

    defp named(arities, skipped) do
      {:ok, facts} = Argus.Pipeline.extract(@modules, extractors: [])

      for(
        [_func, _mod, name, arity, _exported] <- facts.function_def,
        String.to_integer(arity) in arities,
        name not in skipped,
        uniq: true,
        do: [name]
      )
      |> Enum.sort()
    end

    test "gives the program's own inputs their rows, and each rows' program its own answer" do
      assert [[name] | _] = expected = named([2], [])

      assert Argus.analyze(@modules, @named, inputs: %{of_arity: [[2]], skipped: []}) ==
               {:ok, %{"named" => expected}}

      assert named([2], [name]) != expected

      assert Argus.analyze(@modules, @named, inputs: %{of_arity: [[2]], skipped: [[name]]}) ==
               {:ok, %{"named" => named([2], [name])}}

      assert named([1, 3], []) not in [[], expected]

      assert Argus.analyze(@modules, @named, inputs: %{"of_arity" => [[1], [3]], "skipped" => []}) ==
               {:ok, %{"named" => named([1, 3], [])}}
    end

    test "an input given no rows is missing by name, never empty" do
      assert {:error, %Argus.MissingRelationError{relation: "skipped", reason: :unwritten}} =
               Argus.analyze(@modules, @named, inputs: %{of_arity: [[2]]})
    end

    test "a facts directory is solved with them, and needs no file for them" do
      assert {:ok, facts} = Analysis.extract_facts(@modules, [@named])
      on_exit(fn -> Files.rm_rf!(Path.dirname(facts)) end)

      assert Analysis.run_rules(facts, @named, inputs: %{of_arity: [[2]], skipped: []}) ==
               {:ok, %{"named" => named([2], [])}}

      assert {:error, %Argus.MissingRelationError{relation: "of_arity", reason: :enoent}} =
               Analysis.run_rules(facts, @named, inputs: %{skipped: []})
    end

    test "rows that cannot be the program's own inputs' are refused, saying why" do
      assert_raise ArgumentError, ~r/`function_def` is a relation of argus's facts/, fn ->
        Argus.analyze(@modules, @named, inputs: %{function_def: []})
      end

      assert_raise ArgumentError, ~r/`call_edge` is a relation of a stage/, fn ->
        Argus.analyze(@modules, @named, inputs: %{call_edge: []})
      end

      assert_raise ArgumentError,
                   ~r/"two" is no value of the type `int32`.*`of_arity.arity`/,
                   fn ->
                     Argus.analyze(@modules, @named, inputs: %{of_arity: [["two"]], skipped: []})
                   end

      assert_raise ArgumentError, ~r/gives rows to the inputs of a rule module's own/, fn ->
        Argus.analyze(@modules, :ets, inputs: %{of_arity: [[2]]})
      end
    end
  end

  test "a module that is no rule module is refused by name" do
    assert {:error, {:rules_not_written, String, :not_a_rule_module} = reason} =
             Argus.analyze(@modules, {:rules, String})

    assert Argus.FlowLog.describe_error(reason) =~ "String is no rule module"
    assert {:error, ^reason} = Analysis.extract_facts(@modules, [{:rules, String}])
    assert {:error, ^reason} = Analysis.input_relations({:rules, String})
  end
end
