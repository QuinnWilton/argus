defmodule Herbrand.Pass.Constructors.Statements do
  @moduledoc false

  # The lowered program's statements, from the plan
  # `Herbrand.Pass.Constructors` makes: each rule and fact as it was
  # lowered, the relations of each constructor with the rules that fill
  # them level by level, and what a host reads a stop from: the counts
  # of the types that limit their values, and the bounds reached. Each statement comes with the statement of
  # the written program it stands for.

  import Herbrand.Name, only: [key: 1]
  import Herbrand.Pass.Constructors.Lowering, only: [held: 2]
  import Herbrand.Pass.Constructors.Made, except: [bound: 0]

  alias Herbrand.IR
  alias Herbrand.Pass.Constructors.Made
  alias Herbrand.Pass.Constructors.Plan
  alias Herbrand.Values.Schema

  @bound Made.bound()

  # ---------------------------------------------------------------------------
  # The lowered program's statements, each with its source
  # ---------------------------------------------------------------------------

  @doc false
  @spec statements(Plan.t()) :: [{IR.statement(), non_neg_integer()}]
  def statements(plan) do
    schema = plan.schema
    builders = plan.builders

    declared =
      for {%IR.TypeDecl{name: name} = decl, index} <- Enum.with_index(plan.flat.statements),
          Schema.declares?(decl),
          into: %{},
          do: {name, index}

    main =
      Enum.flat_map(plan.lowered, fn {index, made} ->
        Enum.flat_map(made, fn
          {:keep, %IR.TypeDecl{name: name} = decl} ->
            if Schema.declares?(decl),
              do: for(made <- constructors(name, plan), do: {made, index}),
              else: [{decl, index}]

          {:keep, statement} ->
            [{statement, index}]

          {:built, constructor, args} ->
            [{{:built, %IR.Fact{relation: built(builders, constructor, 0), args: args}}, index}]

          {:reached, type} ->
            [{{:built, %IR.Fact{relation: @bound, args: [%IR.Str{value: type}]}}, index}]

          {:held, relation} ->
            [{{:built, keeper(relation, plan)}, index}]

          {:hoisted, at, %IR.Rule{heads: [head]} = rule} ->
            %IR.Atom{relation: {:build, constructor}} = head

            [
              {{:built, %{rule | heads: [%{head | relation: built(builders, constructor, at)}]}},
               index}
            ]

          {:rule, at, %IR.Rule{heads: heads, body: body} = rule} ->
            body = Enum.map(body, &named(&1, builders, at))

            if nil in body do
              for {:held, relation} <- held(hd(heads).relation, plan.limits),
                  do: {{:built, keeper(relation, plan)}, index}
            else
              heads =
                Enum.map(heads, fn
                  %IR.Atom{relation: {:build, constructor}} = head ->
                    %{head | relation: built(builders, constructor, at)}

                  head ->
                    head
                end)

              [{%{rule | heads: heads, body: body}, index}]
            end
        end)
      end)

    outputs =
      for {%IR.Output{relation: name}, index} <- Enum.with_index(plan.flat.statements),
          %IR.Relation{fields: fields} <- [plan.relations[key(name)]],
          field <- fields,
          type <- Schema.reached(schema, IR.column_type(field.type)),
          constructor <- Schema.constructors(schema, type),
          relation = final(plan.builders, constructor),
          relation != nil,
          uniq: true,
          do: {relation, index}

    written = for %IR.Output{relation: name} <- plan.flat.statements, do: key(name)

    outputs =
      outputs
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.reject(fn {relation, _index} -> key(relation) in written end)
      |> Enum.map(fn {relation, index} -> {%IR.Output{relation: relation}, index} end)

    # A type names only types declared before it, and an id's type names
    # none: every one comes first, whatever record holds it.
    ids =
      for {name, index} <- Enum.sort_by(declared, &elem(&1, 1)) do
        {%IR.TypeDecl{name: name, kind: :subtype, type: :id128}, index}
      end

    # Two facts that hold one value build it once, and two rules that
    # build one value ahead of a recursion are one rule.
    {main, _built} =
      Enum.flat_map_reduce(main, %{}, fn
        {{:built, fact}, index}, built ->
          if is_map_key(built, fact),
            do: {[], built},
            else: {[{fact, index}], Map.put(built, fact, true)}

        entry, built ->
          {[entry], built}
      end)

    ids ++ main ++ outputs ++ counts(plan, declared) ++ bounds(plan, declared)
  end

  # The rule that keeps a relation derived by a rule: its rows, from
  # its rows.
  defp keeper(relation, plan) do
    %IR.Relation{name: name, fields: fields} = Map.fetch!(plan.relations, key(relation))
    row = Enum.map(fields, &%IR.Var{name: variable(&1.name)})

    %IR.Rule{
      heads: [%IR.Atom{relation: name, args: row}],
      body: [%IR.Atom{relation: name, args: row}]
    }
  end

  # What says a bound was reached: the output of list types built past
  # their `max:`, and a limit on each relation that counts the values of
  # a type with a `bound:`. A type's values are counted whole in its
  # `__ids` relation, which holds every value of every constructor once
  # the rules that build them are done, and, where a recursion builds
  # them, in the relation it builds them into: an engine stops there
  # while the recursion still grows, and a recursion that would never
  # end is stopped.
  defp bounds(plan, declared) do
    last = declared |> Map.values() |> Enum.max(fn -> 0 end)

    reached =
      if reached?(plan) do
        [
          %IR.Relation{name: @bound, fields: [%IR.Field{name: "type", type: :symbol}]},
          %IR.Output{relation: @bound}
        ]
      else
        []
      end

    limits =
      for {relation, type} <- plan.joined ++ counted_types(plan), uniq: true do
        %IR.Limit{relation: relation, rows: Schema.bound(plan.schema, type)}
      end

    Enum.map(reached ++ limits, &{&1, last})
  end

  @doc false
  @spec counted_types(Plan.t()) :: [{String.t(), String.t()}]
  def counted_types(plan) do
    for type <- plan.counts |> Map.keys() |> Enum.sort(), do: {ids(type), type}
  end

  # A constructor's atom under the name of the relation a rule at `at`
  # reads, or `nil` for one no rule at or below `at` builds: the rule
  # then derives nothing.
  defp named(%IR.Atom{relation: {:read, constructor}} = atom, builders, at) do
    case read(builders, constructor, at) do
      nil -> nil
      relation -> %{atom | relation: relation}
    end
  end

  defp named(%IR.Atom{relation: {:built, constructor}} = atom, builders, at),
    do: %{atom | relation: built(builders, constructor, at)}

  defp named(literal, _builders, _at), do: literal

  # A type's constructor relations, the rules of their unions, and the
  # inputs of the values a solve is given.
  defp constructors(type, plan) do
    for constructor <- Schema.constructors(plan.schema, type),
        levels = Map.get(plan.builders, constructor, []),
        held =
          if(levels == [],
            do: [],
            else: relations(constructor, levels, plan) ++ givens(constructor, plan)
          ),
        statement <- held do
      statement
    end
  end

  defp givens(constructor, plan) do
    if constructor in plan.given do
      fields = fields(constructor, plan.schema)
      row = Enum.map(fields, &%IR.Var{name: variable(&1.name)})
      given = given(constructor)

      [
        %IR.Relation{name: given, fields: fields, mode: :mutable},
        %IR.Input{relation: given},
        %IR.Rule{
          heads: [%IR.Atom{relation: built(plan.builders, constructor, 0), args: row}],
          body: [%IR.Atom{relation: given, args: row}]
        }
      ]
    else
      []
    end
  end

  defp relations(constructor, levels, plan) do
    fields = fields(constructor, plan.schema)
    row = Enum.map(fields, &%IR.Var{name: variable(&1.name)})
    declare = &%IR.Relation{name: &1, fields: fields}

    copy = fn to, from ->
      %IR.Rule{
        heads: [%IR.Atom{relation: to, args: row}],
        body: [%IR.Atom{relation: from, args: row}]
      }
    end

    case levels do
      [_one] ->
        [declare.(base(constructor))]

      [first | later] ->
        at = &built(plan.builders, constructor, &1)

        {unions, _below} =
          Enum.flat_map_reduce(later, at.(first), fn level, below ->
            union = read(plan.builders, constructor, level)
            {[declare.(union), copy.(union, below), copy.(union, at.(level))], union}
          end)

        Enum.map(levels, &declare.(at.(&1))) ++ unions
    end
  end

  # The columns of a constructor's relation: the id, then its fields.
  defp fields(constructor, schema) do
    [
      %IR.Field{name: "id", type: {:named, constructor.type}}
      | for %{name: name, type: type} <- Schema.columns(schema, constructor) do
          %IR.Field{name: variable(name), type: type}
        end
    ]
  end

  # The relations that count the values of the types that limit them,
  # each put where its type is declared.
  defp counts(plan, declared) do
    for type <- plan.counts |> Map.keys() |> Enum.sort(),
        index = Map.get(declared, type, 0),
        built =
          Enum.filter(Schema.constructors(plan.schema, type), &is_map_key(plan.builders, &1)),
        statement <- counted(type, built, plan.schema) do
      {statement, index}
    end
  end

  # The relation that counts the values of a type that limits them:
  # each id of each constructor the program holds rows of. Two
  # constructors of one type share no id (`Herbrand.Values.identify/2`),
  # so a row is a value.
  #
  # An engine computes what an output depends on, and a relation that
  # only counts is read by none. The last rule reads it into the output
  # of bounds reached; it derives nothing, since no id is of two
  # constructors.
  defp counted(_type, [], _schema), do: []

  defp counted(type, built, schema) do
    ids = ids(type)

    declared = %IR.Relation{
      name: ids,
      fields: [
        %IR.Field{name: "id", type: {:named, type}},
        %IR.Field{name: "constructor", type: :symbol}
      ]
    }

    held =
      for constructor <- built do
        columns = for _column <- Schema.columns(schema, constructor), do: %IR.Wildcard{}

        %IR.Rule{
          heads: [
            %IR.Atom{relation: ids, args: [%IR.Var{name: "id"}, %IR.Str{value: constructor.name}]}
          ],
          body: [%IR.Atom{relation: base(constructor), args: [%IR.Var{name: "id"} | columns]}]
        }
      end

    read = %IR.Rule{
      heads: [%IR.Atom{relation: @bound, args: [%IR.Str{value: type}]}],
      body: [
        %IR.Atom{relation: ids, args: [%IR.Var{name: "id"}, %IR.Var{name: "one"}]},
        %IR.Atom{relation: ids, args: [%IR.Var{name: "id"}, %IR.Var{name: "other"}]},
        %IR.Compare{op: :ne, left: %IR.Var{name: "one"}, right: %IR.Var{name: "other"}}
      ]
    }

    [declared | held] ++ [read]
  end

  # Whether anything derives the output of bounds reached: a rule or a
  # fact that would build a list past its type's `max:`, or the rule
  # that reads the count of a type that limits its values (`counted/3`).
  @doc false
  @spec reached?(Plan.t()) :: boolean()
  def reached?(plan) do
    counted_types(plan) != [] or
      Enum.any?(plan.lowered, fn {_index, made} ->
        Enum.any?(made, fn
          {:reached, _type} -> true
          {:rule, _at, %IR.Rule{heads: [%IR.Atom{relation: @bound}]}} -> true
          _other -> false
        end)
      end)
  end
end
