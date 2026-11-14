defmodule Argus.ValuesRulesTest do
  @moduledoc """
  A union type of the schema's, and a relation with a column of it, as
  `mix argus.gen.rules` writes them: rule modules that compile, and that
  a program reads the facts' values through.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Values.Extractor
  alias Mix.Tasks.Argus.Gen.Rules

  @types Argus.ValuesRulesTest.Written.Types
  @layer Argus.ValuesRulesTest.Written.Layer

  @layer_text """
  // A layer with a relation that holds a value.

  .include "types.dl"

  // Each call a function makes, as a value.
  .decl value_call(caller: func_id, target: target) mutable
  .input value_call
  """

  test "the types' module declares each union after the nominal types, and a layer names it" do
    declared = Extractor.declarations().types

    types =
      Rules.print(Argus.Schema.datalog_types(),
        module: @types,
        types: @types,
        file: "written/types.ex",
        declare: declared
      )

    assert types =~ "type instr_id :: subtype(symbol)"

    assert types =~
             "type callee :: known(mod: symbol, name: symbol, arity: number) | erlang(name: symbol)"

    assert types =~ "type target :: at(site: instr_id, callee: callee) | nowhere()"
    assert types =~ "# Where a function calls out, or nowhere."

    layer = Rules.print(@layer_text, module: @layer, types: @types, file: "written/layer.ex")
    assert layer =~ "relation value_call(caller: func_id, target: target), mode: :mutable"

    # Without a union to declare the source is the printer's own.
    assert Rules.print(Argus.Schema.datalog_types(), module: @types, types: @types, file: "t.ex") ==
             Rules.print(Argus.Schema.datalog_types(),
               module: @types,
               types: @types,
               file: "t.ex",
               declare: []
             )

    Code.compile_string(types)
    Code.compile_string(layer)

    defmodule Reads do
      @moduledoc false
      use Herbrand.Rules

      include Argus.ValuesRulesTest.Written.Layer

      relation site_of(caller: func_id, site: instr_id)
      output site_of

      rule site_of(f, s), do: value_call(f, {:at, s, _})
    end

    # What the lowered program is given is what the facts hold
    # (`Argus.Values.given/1` of the same declarations).
    {:ok, prepared} = Herbrand.FlowLog.prepare(Herbrand.Link.link!(Reads))

    assert prepared.boundary.given |> Map.values() |> Enum.sort() ==
             declared |> Argus.Values.given() |> Enum.map(&to_string(&1.name)) |> Enum.sort()

    value = {:at, "M:f/0#1", {:erlang, "self"}}

    assert {:ok, %{"site_of" => [["M:f/0", "M:f/0#1"]]}} =
             Herbrand.Reference.solve(Herbrand.Link.link!(Reads), %{
               "value_call" => [["M:f/0", value]]
             })
  end

  test "the generated modules are the schema's, which declares no union yet" do
    refute Rules.render(:types) =~ "|"
  end
end
