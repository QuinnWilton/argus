defmodule Argus.Kinds.KindTest do
  @moduledoc """
  A finding's kind (`t:Argus.Findings.kind/0`): its output relation, and
  what its analysis's `kind/2` reads off the row.
  """

  use ExUnit.Case, async: true

  alias Argus.Findings

  defmodule Plain do
    @moduledoc false
    def name, do: :plain

    def output_relations,
      do: [%{name: :leak, fields: [{:func, :symbol, "f"}, {:how, :symbol, "h"}], doc: "A leak."}]
  end

  defmodule Told do
    @moduledoc false
    def name, do: :told
    def output_relations, do: Plain.output_relations()
    def finding(:leak, [func, how]), do: Findings.new(:warning, "Leak by #{how}", "#{func}.")
    def kind(:leak, [_func, "odd"]), do: raise(ArgumentError, "a row this does not read")
    def kind(:leak, [_func, how]), do: how
  end

  defp kinds(mod, rows) do
    {findings, []} = Findings.Build.build(mod, %{"leak" => rows})
    Enum.map(findings, & &1.kind)
  end

  test "is the relation, for an analysis that tells no kinds apart" do
    assert kinds(Plain, [["M:f/0", "drop"]]) == ["leak"]
  end

  test "is the relation and what `kind/2` says of the row" do
    assert kinds(Told, [["M:f/0", "drop"], ["M:g/0", "keep"]]) == ["leak/drop", "leak/keep"]
  end

  test "is the relation alone where `kind/2` does not read the row, and the finding is built" do
    assert kinds(Told, [["M:f/0", "odd"]]) == ["leak"]
  end

  test "every built-in analysis's `kind/2` answers nil for a relation it does not name" do
    for mod <- Argus.Analysis.builtin_analysis_modules(), function_exported?(mod, :kind, 2) do
      assert mod.kind(:no_such_relation, []) == nil
    end
  end
end
