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
    # A function is a value of the schema's `func_id`, which the layer's
    # relation has a column of: it is declared with the extractor's types.
    function = Enum.filter(Argus.Schema.types(), &(&1.name == :func_id))
    declared = function ++ Extractor.declarations().types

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
    assert layer =~ "input value_call(caller: func_id, target: target)"

    # Without a union to declare the source is the printer's own.
    assert Rules.print(Argus.Schema.datalog_types(), module: @types, types: @types, file: "t.ex") ==
             Rules.print(Argus.Schema.datalog_types(),
               module: @types,
               types: @types,
               file: "t.ex",
               declare: []
             )

    # A type that limits its values says so, laid out as `mix format`
    # leaves it.
    limited =
      Rules.print(Argus.Schema.datalog_types(),
        module: @types,
        types: @types,
        file: "t.ex",
        declare: [
          %{
            name: :chain,
            constructors: [
              %{name: :link, fields: [next: {:value, :chain}]},
              %{name: :last, fields: []}
            ],
            limit: 5
          }
        ]
      )

    assert limited =~ "type chain :: link(next: chain) | last(), bound: 5"
    formatted = limited |> Code.format_string!(formatter()) |> IO.iodata_to_binary()
    assert limited == formatted <> "\n"

    Code.compile_string(types)
    Code.compile_string(layer)

    defmodule Reads do
      @moduledoc false
      use Herbrand.Rules

      include Argus.ValuesRulesTest.Written.Layer

      relation site_of(caller: func_id, site: instr_id)
      output site_of

      rule site_of(f, s), do: value_call(f, {:aimed, s, _})

      # An output that holds a target whole may hold one of any
      # constructor, and a callee of any inside it.
      relation whole(caller: func_id, target: target)
      output whole

      rule whole(f, t), do: value_call(f, t)
    end

    # What the lowered program is given is what the facts hold
    # (`Argus.Values.given/1` of the same declarations): it reads the
    # rows of each constructor an output of it may hold.
    {:ok, prepared} =
      Herbrand.FlowLog.prepare(Herbrand.TestCheck.check!(Herbrand.Link.link!(Reads)))

    assert prepared.boundary.given |> Map.values() |> Enum.sort() ==
             declared |> Argus.Values.given() |> Enum.map(&to_string(&1.name)) |> Enum.sort()

    value = {:aimed, "M:f/0#1", {:erlang, "self"}}

    # Herbrand is handed a function as the value, and answers it so.
    assert {:ok, %{"site_of" => [[caller, "M:f/0#1"]]}} =
             Herbrand.Reference.solve(Herbrand.TestCheck.check!(Herbrand.Link.link!(Reads)), %{
               "value_call" => [[Argus.Values.function("M:f/0"), value]]
             })

    assert Argus.Values.function_id(caller) == "M:f/0"
  end

  # The project's formatter, with the statements `Herbrand.Rules` adds.
  defp formatter do
    {options, _} = Code.eval_file(".formatter.exs")
    Keyword.take(options, [:locals_without_parens, :line_length])
  end

  test "the generated modules are the schema's: its unions, which a layer's column names" do
    rendered = String.replace(Rules.render(:types), ~r/\s+/, " ")
    types = Argus.Schema.types()
    assert types != []

    kind = fn
      :symbol -> :symbol
      :number -> :int32
      :int64 -> :int64
      {:value, named} -> {:named, Atom.to_string(named)}
      named -> {:named, Atom.to_string(named)}
    end

    # The types' module declares each of the schema's unions, each
    # constructor with its fields in the schema's order; and the
    # committed module is that text compiled, declaring those unions and
    # no other.
    committed =
      for %Herbrand.IR.TypeDecl{name: name, type: {:union, constructors}} <-
            Argus.Rules.Types.__herbrand__(:ir).statements,
          into: %{},
          do: {name, constructors}

    assert Enum.sort(Map.keys(committed)) == Enum.sort(Enum.map(types, &Atom.to_string(&1.name)))

    for %{name: name, constructors: constructors} <- types do
      assert rendered =~ "type #{name} :: #{hd(constructors).name}("

      expected =
        for %{name: constructor, fields: fields} <- constructors do
          {Atom.to_string(constructor),
           for({field, type} <- fields, do: {Atom.to_string(field), kind.(type)})}
        end

      assert committed[Atom.to_string(name)] == expected
    end

    # A type that limits its values limits them in the module as the
    # schema says, and no other type has a limit.
    limits =
      for %Herbrand.IR.TypeDecl{name: name, type: {:union, _constructors}, bound: limit} <-
            Argus.Rules.Types.__herbrand__(:ir).statements,
          into: %{},
          do: {name, limit}

    for type <- types do
      assert limits[Atom.to_string(type.name)] == Map.get(type, :limit)
    end

    assert Enum.any?(types, &is_map_key(&1, :limit))

    # A layer declares no type: a column of a union names it, and only
    # the relations the schema lists as valued have one.
    layers =
      for {layer, _module} <- Argus.Rules.generated(), layer != :types, do: Rules.render(layer)

    for %{name: name} <- types do
      refute Enum.any?(layers, &(&1 =~ "type #{name} ::"))

      named =
        for layer <- layers,
            [_, relation, fields] <- Regex.scan(~r/^  input (\w+)\(([^)]*)\)/m, layer),
            fields =~ ~r/: #{name}\b/,
            do: String.to_atom(relation)

      valued =
        for {relation, columns} <- Argus.Schema.valued(),
            Enum.any?(columns, &match?({_field, {:value, ^name}}, &1)),
            do: relation

      assert Enum.sort(named) == Enum.sort(valued)
    end
  end
end
