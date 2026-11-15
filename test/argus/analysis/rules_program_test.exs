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

defmodule Argus.Analysis.RulesProgramTest do
  @moduledoc """
  A rule module as a custom program (`{:rules, module}`): written once
  under the store as the file the graph reads, and answered as that
  file is wherever a program is named.
  """

  use ExUnit.Case, async: true

  alias Argus.Analysis
  alias Argus.Analysis.Catalog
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
    on_exit(fn -> Argus.Test.Files.rm_rf!(Path.dirname(facts)) end)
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
    assert String.starts_with?(path, Path.join(Argus.Dirs.dl(), "rules") <> "/")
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

  test "a module that is no rule module is refused by name" do
    assert {:error, {:rules_not_written, String, :not_a_rule_module} = reason} =
             Argus.analyze(@modules, {:rules, String})

    assert Argus.FlowLog.describe_error(reason) =~ "String is no rule module"
    assert {:error, ^reason} = Analysis.extract_facts(@modules, [{:rules, String}])
    assert {:error, ^reason} = Analysis.input_relations({:rules, String})
  end
end
