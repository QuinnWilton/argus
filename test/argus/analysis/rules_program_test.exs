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

  input of_arity(arity: number)
  input skipped(name: symbol)

  relation named(name: symbol)
  output named

  rule named(name) do
    function_def(name: name, arity: arity)
    of_arity(arity)
    not skipped(name)
  end
end

defmodule Argus.Analysis.RulesProgramTest.Handed do
  @moduledoc "A program that answers its own input: a column of each kind a row spells."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  type mark :: seen(by: func_id, times: number) | unseen()

  input handed(
          func: func_id,
          mod: module,
          runs: runs,
          at: where,
          mark: mark,
          times: number,
          word: symbol,
          ratio: f64
        )

  relation back(
             func: func_id,
             mod: module,
             runs: runs,
             at: where,
             mark: mark,
             times: number,
             word: symbol,
             ratio: f64
           )

  output back

  # A program reads a relation of the facts: one with no input is no
  # program an engine keeps.
  rule back(func: f, mod: m, runs: r, at: a, mark: k, times: n, word: w, ratio: x) do
    handed(func: f, mod: m, runs: r, at: a, mark: k, times: n, word: w, ratio: x)
    branch(_, _)
  end
end

defmodule Argus.Analysis.RulesProgramTest.Counted do
  @moduledoc "A program that holds no union value: its rows are read by its text's types."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  input of_arity(arity: number)

  relation counted(arity: number, next: number, word: symbol)
  output counted

  rule counted(n, n + 1, "arity") do
    of_arity(n)
    branch(_, _)
  end
end

defmodule Argus.Analysis.RulesProgramTest do
  @moduledoc """
  A rule module as a custom program (`{:rules, module}`): written once
  under the store as the file the graph reads, and answered as that
  file is wherever a program is named.
  """

  use ExUnit.Case, async: true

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
    assert Argus.Run.analyze(@modules, {:dl, path}) == {:ok, %{"exported_caller" => rows}}

    # Over a facts directory made for it, and the relations it reads.
    assert {:ok, facts} = Argus.FactsDir.extract(@modules, [@rules])
    on_exit(fn -> Files.rm_rf!(Path.dirname(facts)) end)
    assert Argus.FactsDir.run_rules(facts, @rules) == {:ok, %{"exported_caller" => rows}}
    assert {:ok, inputs} = Argus.FactsDir.input_relations(@rules)
    assert "function_def" in inputs and "call_edge" in inputs

    assert Argus.Analysis.Catalog.filter_to_outputs(%{"exported_caller" => rows}, @rules) ==
             %{"exported_caller" => rows}
  end

  test "is written once, under the store, in a directory its text names" do
    assert {:ok, {:dl, path}} = Catalog.written(@rules)
    assert Catalog.written(@rules) == {:ok, {:dl, path}}
    assert Catalog.rules_path(@rules) == {:ok, path}

    assert Path.basename(path) == "exported.dl"
    assert String.starts_with?(path, Path.join([Argus.Store.root(), "dl", "rules"]) <> "/")
    # The program whole: it includes nothing.
    refute File.read!(path) =~ ".include"
    # Nothing is left of the writing.
    assert path |> Path.dirname() |> Path.dirname() |> File.ls!() |> Enum.filter(&(&1 =~ ~r/^\./)) ==
             []

    # A built-in and a program's file are named as they are.
    assert Catalog.written(:mailbox) == {:ok, :mailbox}
    assert Catalog.written({:dl, "x.dl"}) == {:ok, {:dl, "x.dl"}}
    assert Catalog.written_each([:mailbox, @rules]) == {:ok, [:mailbox, {:dl, path}]}
  end

  test "two modules of the same program are each written, in the one directory" do
    assert {:ok, {:dl, path}} = Catalog.written(@rules)
    assert {:ok, {:dl, again}} = Catalog.written({:rules, __MODULE__.ExportedAgain})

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

    test "takes for a column what a row holds for it, so a row read out can be given" do
      rows = [
        [
          "Demo:run/1",
          "Demo.Server",
          "Demo:loop/0",
          {:at, "Demo:run/1#3"},
          {:seen, "Demo:run/1", 2},
          3,
          "word",
          0.5
        ],
        # A float is a float both ways.
        ["Demo:stop/0", "dynamic", "dynamic", {:nowhere}, {:unseen}, -1, "", -2.5e-3],
        ["Demo:stop/0", "dynamic", "dynamic", {:nowhere}, {:unseen}, 1, "", 2.0e10]
      ]

      handed = {:rules, __MODULE__.Handed}
      assert {:ok, %{"back" => back}} = Argus.analyze(@modules, handed, inputs: %{handed: rows})
      assert Enum.sort(back) == Enum.sort(rows)

      # And given again, they are the same rows.
      assert {:ok, %{"back" => again}} = Argus.analyze(@modules, handed, inputs: %{handed: back})
      assert Enum.sort(again) == Enum.sort(rows)
    end

    test "a function, a module and a `runs` have the text alone" do
      handed = {:rules, __MODULE__.Handed}
      row = ["Demo:run/1", "Demo.Server", "dynamic", {:nowhere}, {:unseen}, 0, "", 0.25]

      for {at, tuple, type} <- [
            {0, {:mfa, "Demo", "run", 1}, "func_id"},
            {1, {:mod, "Demo.Server"}, "module"},
            {2, {:dynamic}, "runs"}
          ] do
        message =
          assert_raise ArgumentError, fn ->
            Argus.analyze(@modules, handed, inputs: %{handed: [List.replace_at(row, at, tuple)]})
          end

        assert message.message =~ "`#{type}`"
        assert message.message =~ "`handed."
      end

      # Inside a value too.
      assert_raise ArgumentError, ~r/`handed.mark`'s `by`.*`func_id`/s, fn ->
        inside = List.replace_at(row, 4, {:seen, {:mfa, "Demo", "run", 1}, 1})
        Argus.analyze(@modules, handed, inputs: %{handed: [inside]})
      end

      # A number is an integer, and its digits are no number.
      assert_raise ArgumentError,
                   ~r/"0" is given in column 6, `times`, of the input `handed`/,
                   fn ->
                     Argus.analyze(@modules, handed,
                       inputs: %{handed: [List.replace_at(row, 5, "0")]}
                     )
                   end
    end

    test "a program that holds no union value answers its numbers as integers" do
      counted = {:rules, __MODULE__.Counted}

      assert {:ok, %{"counted" => rows}} =
               Argus.analyze(@modules, counted, inputs: %{of_arity: [[2], [10]]})

      assert Enum.sort(rows) == [[2, 3, "arity"], [10, 11, "arity"]]

      # It has no sidecar: the types are its text's.
      assert {:ok, {:dl, path}} = Catalog.written(counted, %{of_arity: [[2], [10]]})
      assert Argus.FlowLog.Values.read(path) == :none

      # Over a facts directory too.
      assert {:ok, facts} = Argus.FactsDir.extract(@modules, [counted])
      on_exit(fn -> Files.rm_rf!(Path.dirname(facts)) end)

      assert {:ok, %{"counted" => rows}} =
               Argus.FactsDir.run_rules(facts, counted, inputs: %{of_arity: [[2], [10]]})

      assert Enum.sort(rows) == [[2, 3, "arity"], [10, 11, "arity"]]
    end

    test "an input given no rows is missing by name, never empty" do
      assert {:error, %Argus.MissingRelationError{relation: "skipped", reason: :unwritten}} =
               Argus.analyze(@modules, @named, inputs: %{of_arity: [[2]]})
    end

    test "a facts directory is solved with them, and needs no file for them" do
      assert {:ok, facts} = Argus.FactsDir.extract(@modules, [@named])
      on_exit(fn -> Files.rm_rf!(Path.dirname(facts)) end)

      assert Argus.FactsDir.run_rules(facts, @named, inputs: %{of_arity: [[2]], skipped: []}) ==
               {:ok, %{"named" => named([2], [])}}

      assert {:error, %Argus.MissingRelationError{relation: "of_arity", reason: :enoent}} =
               Argus.FactsDir.run_rules(facts, @named, inputs: %{skipped: []})
    end

    test "rows that cannot be the program's own inputs' are refused, saying why" do
      assert_raise ArgumentError, ~r/`function_def` is a relation of argus's facts/, fn ->
        Argus.analyze(@modules, @named, inputs: %{function_def: []})
      end

      assert_raise ArgumentError, ~r/`call_edge` is a relation of a stage/, fn ->
        Argus.analyze(@modules, @named, inputs: %{call_edge: []})
      end

      assert_raise ArgumentError,
                   ~r/"two" is given in column 1, `arity`, of the input `of_arity`.* is no `number`/,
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
    assert {:error, ^reason} = Argus.FactsDir.extract(@modules, [{:rules, String}])
    assert {:error, ^reason} = Argus.FactsDir.input_relations({:rules, String})
  end
end
