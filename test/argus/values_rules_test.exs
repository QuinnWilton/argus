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

    assert types =~ "type target :: aimed(site: instr_id, callee: callee) | idle()"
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

      rule site_of(f, s), do: value_call(f, {:aimed, s, _})
    end

    # What the lowered program is given is what the facts hold
    # (`Argus.Values.given/1` of the same declarations).
    {:ok, prepared} = Herbrand.FlowLog.prepare(Herbrand.Link.link!(Reads))

    assert prepared.boundary.given |> Map.values() |> Enum.sort() ==
             declared |> Argus.Values.given() |> Enum.map(&to_string(&1.name)) |> Enum.sort()

    value = {:aimed, "M:f/0#1", {:erlang, "self"}}

    assert {:ok, %{"site_of" => [["M:f/0", "M:f/0#1"]]}} =
             Herbrand.Reference.solve(Herbrand.Link.link!(Reads), %{
               "value_call" => [["M:f/0", value]]
             })
  end

  test "the generated modules are the schema's: its unions, which a layer's column names" do
    rendered = Rules.render(:types)

    # The types' module declares the schema's unions, each constructor
    # with its fields in the schema's order, after the nominal types.
    [source, where, span_end, some_func, via] = Argus.Schema.types()
    assert Enum.map(via.constructors, & &1.name) == [:callee, :own_code, :dynamic_callee]
    assert Enum.map(span_end.constructors, & &1.name) == [:ends_at, :unended, :wrapper]
    assert Enum.map(some_func.constructors, & &1.name) == [:func, :no_func]

    union =
      Enum.map_join(source.constructors, " | ", fn %{name: name, fields: fields} ->
        "#{name}(" <>
          Enum.map_join(fields, ", ", fn {field, kind} -> "#{field}: #{kind}" end) <> ")"
      end)

    assert union =~ "param(pos: symbol) | result(call: instr_id)"
    assert union =~ "| self() |"
    assert String.replace(rendered, ~r/\s+/, " ") =~ "type source :: #{union} #"

    assert Regex.scan(~r/^  type (\w+) ::/m, rendered) |> Enum.map(&List.last/1) ==
             ["func_id", "instr_id", "label", "source", "where", "span_end", "some_func", "via"]

    assert String.replace(rendered, ~r/\s+/, " ") =~
             "type where :: at(site: instr_id) | nowhere() | somewhere() #"

    assert Enum.map(where.constructors, & &1.name) == [:at, :nowhere, :somewhere]

    # The committed module is that text compiled: it declares the unions
    # as the rules read them, and no other.
    assert [
             %Herbrand.IR.TypeDecl{name: "source", kind: :alias, type: {:union, constructors}},
             %Herbrand.IR.TypeDecl{name: "where", kind: :alias, type: {:union, _}},
             %Herbrand.IR.TypeDecl{name: "span_end", kind: :alias, type: {:union, _}},
             %Herbrand.IR.TypeDecl{name: "some_func", kind: :alias, type: {:union, _}},
             %Herbrand.IR.TypeDecl{name: "via", kind: :alias, type: {:union, _}}
           ] =
             for(
               %Herbrand.IR.TypeDecl{type: {kind, _}} = type <-
                 Argus.Rules.Types.__herbrand__(:ir).statements,
               kind in [:union, :list],
               do: type
             )

    kind = fn
      :symbol -> :symbol
      named -> {:named, Atom.to_string(named)}
    end

    expected =
      for %{name: name, fields: fields} <- source.constructors do
        {Atom.to_string(name),
         for({field, type} <- fields, do: {Atom.to_string(field), kind.(type)})}
      end

    assert constructors == expected

    # A layer declares no type: a column of the union names it, and only
    # the relations the schema lists as valued have one.
    layers = for {layer, _module} <- Rules.targets(), layer != :types, do: Rules.render(layer)
    refute Enum.any?(layers, &(&1 =~ "type source"))

    named =
      for layer <- layers,
          [_, relation, fields] <- Regex.scan(~r/^  relation (\w+)\(([^)]*)\)/m, layer),
          fields =~ ~r/: source\b/ do
        assert length(Regex.scan(~r/: source\b/, fields)) == 1
        assert fields =~ "source: source"
        String.to_atom(relation)
      end

    sourced =
      for {relation, columns} <- Argus.Schema.valued(),
          Enum.any?(columns, &match?({_field, {:value, :source}}, &1)),
          do: relation

    assert Enum.sort(named) == Enum.sort(sourced)
  end
end
