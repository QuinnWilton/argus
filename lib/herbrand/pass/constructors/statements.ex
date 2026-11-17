defmodule Herbrand.Pass.Constructors.Statements do
  @moduledoc false

  # The lowered program's statements, from the plan
  # `Herbrand.Pass.Constructors` makes: each rule and fact as it was
  # lowered, the relations of each constructor with the rules that fill
  # them level by level, and what a host reads a stop from: the
  # collisions of ids, the counts of the types that limit their values,
  # and the bounds reached. Each statement comes with the statement of
  # the written program it stands for.

  import Herbrand.Name, only: [key: 1]
  import Herbrand.Pass.Constructors.Made, except: [collision: 0, bound: 0]

  alias Herbrand.IR
  alias Herbrand.Pass.Constructors.Made
  alias Herbrand.Values.Schema

  @collision Made.collision()
  @bound Made.bound()

  @typedoc "The plan `Herbrand.Pass.Constructors` makes of a program, which its statements are read off."
  @type plan :: map()

  # ---------------------------------------------------------------------------
  # The lowered program's statements, each with its source
  # ---------------------------------------------------------------------------

  @doc false
  @spec statements(plan()) :: [{IR.statement(), non_neg_integer()}]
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

          {:compared, constructor, row} ->
            if is_map_key(plan.compared, constructor),
              do: [{{:built, %IR.Fact{relation: compared_name(constructor), args: row}}, index}],
              else: []

          {:mutual, _constructor} ->
            []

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

            # A compared term of a constructor nothing holds it apart
            # from has no relation.
            unheld? =
              case heads do
                [%IR.Atom{relation: {:compare, constructor}}] ->
                  not is_map_key(plan.compared, constructor)

                _other ->
                  false
              end

            if nil in body or unheld? do
              for {:held, relation} <- held(hd(heads).relation, plan),
                  do: {{:built, keeper(relation, plan)}, index}
            else
              heads =
                Enum.map(heads, fn
                  %IR.Atom{relation: {:build, constructor}} = head ->
                    %{head | relation: built(builders, constructor, at)}

                  %IR.Atom{relation: {:compare, constructor}} = head ->
                    %{head | relation: compared_name(constructor)}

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
          relation = final(plan, constructor),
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
        {%IR.TypeDecl{name: name, kind: :subtype, type: :uint64}, index}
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

    ids ++ main ++ outputs ++ collisions(plan, declared) ++ bounds(plan, declared)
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
  @spec counted_types(plan()) :: [{String.t(), String.t()}]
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
        statement <- held ++ comparisons(constructor, plan) do
      statement
    end
  end

  # The relation of the terms of a constructor that rules only compare.
  defp comparisons(constructor, plan) do
    if is_map_key(plan.compared, constructor) do
      [%IR.Relation{name: compared_name(constructor), fields: fields(constructor, plan.schema)}]
    else
      []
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

  # Whether the lowered program has rules that look for two values
  # under one id, and so the output that says they found some.
  @doc false
  @spec collides?(plan()) :: boolean()
  def collides?(plan) do
    Enum.any?(collisions(plan, %{}), &match?({%IR.Output{relation: @collision}, _index}, &1))
  end

  # Two values of one type under one id: two rows of a constructor with
  # one id and a field that differs, or a list's cell under the empty
  # list's id. Rows of two constructors never share one.
  # `plan.collide` holds the constructors whose rows the solve itself
  # holds to one for each id: every one it has rows of, or, where its
  # given rows were checked ahead of it (`needed/8`), those it builds.
  # A program with none has no collision output.
  defp collisions(plan, declared) do
    schema = plan.schema

    types =
      (Map.keys(plan.builders) ++ Map.keys(plan.compared))
      |> Enum.map(& &1.type)
      |> Enum.uniq()
      |> Enum.sort()

    found = fn type -> %IR.Atom{relation: @collision, args: [%IR.Str{value: type}]} end

    built = fn type ->
      Enum.filter(Schema.constructors(schema, type), &is_map_key(plan.builders, &1))
    end

    rules =
      for type <- types,
          index = Map.get(declared, type, 0),
          held = Enum.filter(built.(type), &is_map_key(plan.collide, &1)),
          statement <-
            collisions(held, found.(type), schema) ++
              compared_collisions(type, found.(type), plan) do
        {statement, index}
      end

    counts =
      for type <- types,
          is_map_key(plan.counts, type),
          index = Map.get(declared, type, 0),
          statement <- counted(type, built.(type), schema, rules != []) do
        {statement, index}
      end

    last = declared |> Map.values() |> Enum.max(fn -> 0 end)

    if rules == [] do
      counts
    else
      [
        {%IR.Relation{name: @collision, fields: [%IR.Field{name: "type", type: :symbol}]}, last},
        {%IR.Output{relation: @collision}, last}
        | rules
      ] ++ counts
    end
  end

  defp collisions(held, found, schema) do
    within =
      for constructor <- held,
          rule <- shared(found, base(constructor), base(constructor), constructor, schema) do
        rule
      end

    empty =
      for %{name: name} = cell <- held, name == Schema.cell() do
        columns = for _column <- Schema.columns(schema, cell), do: %IR.Wildcard{}

        %IR.Rule{
          heads: [found],
          body: [%IR.Atom{relation: base(cell), args: [%IR.Int{value: 0} | columns]}]
        }
      end

    within ++ empty
  end

  # The relation that counts the values of a type that limits them:
  # each id of each constructor the program holds rows of. Two
  # constructors of one type share no id (`Herbrand.Values.identify/3`),
  # so a row is a value.
  #
  # Where two values share an id a solve derives rows the definition
  # does not: a join on the shared id holds for a pair it should not,
  # and what that rule builds is counted. A count such a solve reaches
  # says nothing of the definition's, and the solve's answer is the
  # collision. So nothing is counted in a solve that finds one
  # (`collides?`: the program has rules that look): the limit is not
  # reached there, the solve ends, and the collision is read.
  #
  # An engine computes what an output depends on, and a relation that
  # only counts is read by none. The last rule reads it into the output
  # of bounds reached; it derives nothing, since no id is of two
  # constructors.
  defp counted(_type, [], _schema, _collides?), do: []

  defp counted(type, built, schema, collides?) do
    ids = ids(type)

    declared = %IR.Relation{
      name: ids,
      fields: [
        %IR.Field{name: "id", type: {:named, type}},
        %IR.Field{name: "constructor", type: :symbol}
      ]
    }

    clear =
      if collides?,
        do: [%IR.Not{literal: %IR.Atom{relation: @collision, args: [%IR.Wildcard{}]}}],
        else: []

    held =
      for constructor <- built do
        columns = for _column <- Schema.columns(schema, constructor), do: %IR.Wildcard{}

        %IR.Rule{
          heads: [
            %IR.Atom{relation: ids, args: [%IR.Var{name: "id"}, %IR.Str{value: constructor.name}]}
          ],
          body: [
            %IR.Atom{relation: base(constructor), args: [%IR.Var{name: "id"} | columns]} | clear
          ]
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

  # A row of one relation and a row of another under one id, with a
  # column that differs: one rule for each column of the constructor.
  defp shared(found, one, other, constructor, schema) do
    columns = Schema.columns(schema, constructor)

    for at <- 0..(length(columns) - 1)//1 do
      row = fn name ->
        for {_column, index} <- Enum.with_index(columns) do
          if index == at, do: %IR.Var{name: name}, else: %IR.Wildcard{}
        end
      end

      id = %IR.Var{name: "id"}

      %IR.Rule{
        heads: [found],
        body: [
          %IR.Atom{relation: one, args: [id | row.("one")]},
          %IR.Atom{relation: other, args: [id | row.("other")]},
          %IR.Compare{op: :ne, left: %IR.Var{name: "one"}, right: %IR.Var{name: "other"}}
        ]
      }
    end
  end

  # A term that is only compared under the id of another value: of a
  # row of its constructor, which is a value the solve was given or
  # built; of another compared term, where a rule compares two with
  # each other; or, a list's cell, of the empty list.
  defp compared_collisions(type, found, plan) do
    schema = plan.schema

    for constructor <- Schema.constructors(schema, type),
        is_map_key(plan.compared, constructor),
        compared = compared_name(constructor),
        rule <-
          if(is_map_key(plan.builders, constructor),
            do: shared(found, compared, base(constructor), constructor, schema),
            else: []
          ) ++
            if(Map.fetch!(plan.compared, constructor),
              do: shared(found, compared, compared, constructor, schema),
              else: []
            ) ++
            if(constructor.name == Schema.cell(),
              do: [
                %IR.Rule{
                  heads: [found],
                  body: [
                    %IR.Atom{
                      relation: compared,
                      args: [
                        %IR.Int{value: 0}
                        | for(_column <- Schema.columns(schema, constructor), do: %IR.Wildcard{})
                      ]
                    }
                  ]
                }
              ],
              else: []
            ) do
      rule
    end
  end

  # Whether anything derives the output of bounds reached: a rule or a
  # fact that would build a list past its type's `max:`, or the rule
  # that reads the count of a type that limits its values (`counted/4`).
  @doc false
  @spec reached?(plan()) :: boolean()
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

  # A rule the pass leaves out was still a rule of its head's relation,
  # and a relation is held to its limit when a rule derives it: the
  # relation keeps one, which derives nothing.
  @doc false
  @spec held(term(), %{:limits => map(), optional(atom()) => term()}) ::
          [{:held, String.t()}]
  def held(relation, ctx) when is_binary(relation),
    do: if(is_map_key(ctx.limits, key(relation)), do: [{:held, relation}], else: [])

  def held(_constructor, _ctx), do: []
end
