defmodule Herbrand.Pass.Constructors.Plan do
  @moduledoc false

  # What the pass knows of a whole program before it writes a statement:
  # every statement lowered, and from those which levels build each
  # constructor's rows, which constructors an input gives, and which
  # types count their values. The lowered
  # program's statements (`Herbrand.Pass.Constructors.Statements`) and
  # its boundary are read off it.

  import Herbrand.Name, only: [key: 1]
  import Herbrand.Pass.Constructors.Made, only: [built: 3, ids: 1]

  alias Herbrand.IR
  alias Herbrand.Pass.Constructors.Context
  alias Herbrand.Pass.Constructors.Levels
  alias Herbrand.Pass.Constructors.Lowering
  alias Herbrand.Pass.Constructors.Made
  alias Herbrand.Pass.Constructors.Rule
  alias Herbrand.Typing
  alias Herbrand.Values.Resolve
  alias Herbrand.Values.Schema

  @enforce_keys [
    :flat,
    :written,
    :schema,
    :relations,
    :live,
    :limits,
    :lowered,
    :builders,
    :given,
    :counts,
    :uncounted,
    :joined,
    :counted
  ]
  defstruct @enforce_keys

  @typedoc """
  The plan:

    * `flat`, `written` — the program, each term resolved to its union,
      and the name each relation was written under where a pass before
      this one renamed it;
    * `schema`, `relations`, `live`, `limits` — the program's types,
      its relations by name in lower case, those an output depends on,
      and those held to a limit of rows;
    * `lowered` — each statement's place in the program with what takes
      it (`t:Herbrand.Pass.Constructors.Lowering.entry/0`);
    * `builders` — the levels at which each constructor's rows are
      built: by a rule, by a fact, or given by an input (level 0);
    * `given` — the constructors whose given rows the solve reads;
    * `counts`, `uncounted` — the types whose values the solve counts
      against their `bound:`, each with it, and those it leaves to
      whoever gives it its values;
    * `joined` — the relations a rule in a recursion reads its own
      values back from, each with the type it is counted against;
    * `counted` — the type each relation held to a type's `bound:`
      counts, by the relation's name in lower case.
  """
  @type t :: %__MODULE__{
          flat: IR.Program.t(),
          written: %{String.t() => String.t()},
          schema: Schema.t(),
          relations: %{String.t() => IR.Relation.t()},
          live: %{String.t() => true},
          limits: %{String.t() => true},
          lowered: [{non_neg_integer(), [Lowering.entry()]}],
          builders: Made.builders(),
          given: [Schema.constructor()],
          counts: %{String.t() => non_neg_integer()},
          uncounted: %{String.t() => non_neg_integer()},
          joined: [{String.t(), String.t()}],
          counted: %{String.t() => String.t()}
        }

  # The plan of a flat program.
  @doc false
  @spec build(IR.Program.t(), %{String.t() => String.t()}) :: t()
  def build(%IR.Program{} = flat, written) do
    # A term of a name two unions declare says which it is of.
    flat = Resolve.program(flat)
    schema = Schema.new(flat)

    relations =
      for %IR.Relation{name: name} = relation <- flat.statements, into: %{} do
        {key(name), relation}
      end

    {live, level, recursive} = Levels.levels(flat, relations)

    # The constructors an input's rows may hold values of: those the
    # value columns of an input some output depends on reach.
    given =
      for %IR.Input{relation: name} <- flat.statements,
          is_map_key(live, key(name)),
          %IR.Relation{fields: fields} <- [relations[key(name)]],
          %IR.Field{type: type} <- fields,
          reached <- Schema.reached(schema, IR.column_type(type)),
          constructor <- Schema.constructors(schema, reached),
          uniq: true,
          do: constructor

    ctx = %Context{
      schema: schema,
      relations: relations,
      typing: typing(schema, relations),
      level: level,
      recursive: recursive,
      limits: for(%IR.Limit{relation: name} <- flat.statements, into: %{}, do: {key(name), true})
    }

    # Each statement as what takes its place, constructor relations
    # still named by what they hold: `{:read | :build, constructor}`.
    # Lowered once to learn which constructors a recursion takes apart
    # (`apart/3`), and again where a value was built ahead of its rule
    # for a constructor that none does.
    lowered = lower_program(Enum.with_index(flat.statements), live, ctx, recursive)

    builders =
      for {_index, made} <- lowered,
          {kind, at, %IR.Rule{heads: heads}} when kind in [:rule, :hoisted] <- made,
          %IR.Atom{relation: {:build, constructor}} <- heads,
          reduce: %{} do
        acc -> Map.update(acc, constructor, [at], &[at | &1])
      end

    builders =
      for {_index, made} <- lowered,
          {:built, constructor, _args} <- made,
          reduce: builders do
        acc -> Map.update(acc, constructor, [0], &[0 | &1])
      end

    # The constructors the program's own rules and facts build.
    made = Map.new(builders, fn {constructor, _levels} -> {constructor, true} end)

    {counts, uncounted} = counts(Map.keys(made), given, schema)

    # The solve reads a constructor's given rows only where it needs the
    # rows themselves (`needed/6`).
    given = needed(given, lowered, flat, relations, schema, counts)

    # A given row is a row of level 0, as a fact's is.
    builders =
      Enum.reduce(given, builders, fn constructor, acc ->
        Map.update(acc, constructor, [0], &[0 | &1])
      end)

    builders = Map.new(builders, fn {constructor, levels} -> {constructor, usort(levels)} end)

    # The relations a rule in a recursion reads its own values back
    # from, each counted against its type's limit.
    joined =
      for {_index, made} <- lowered,
          {:rule, at, %IR.Rule{body: body}} <- made,
          %IR.Atom{relation: {:built, constructor}} <- body,
          uniq: true,
          do: {built(builders, constructor, at), constructor.type}

    counted =
      for {type, _limit} <- counts,
          into: Map.new(joined, fn {relation, type} -> {key(relation), type} end),
          do: {key(ids(type)), type}

    %__MODULE__{
      flat: flat,
      written: written,
      schema: schema,
      relations: relations,
      live: live,
      given: given,
      limits: ctx.limits,
      lowered: lowered,
      joined: joined,
      counted: counted,
      counts: counts,
      uncounted: uncounted,
      builders: builders
    }
  end

  # What a rule's variables are typed against (`Herbrand.Typing`).
  defp typing(schema, relations) do
    Typing.context(
      schema,
      for({_key, %IR.Relation{name: name, fields: fields}} <- relations, do: {name, fields})
    )
  end

  # The types whose values the solve counts against their `bound:`,
  # each with its limit, and those it leaves to whoever gives it its
  # values. It counts every limited type it builds a value of, the
  # given values with the built. A program that builds none holds only
  # the values it is given, and whoever gives them answers for their
  # number (`Herbrand.Values.encode/2`).
  defp counts(made, given, schema) do
    limited = fn constructors ->
      for %{type: type} <- constructors,
          limit = Schema.bound(schema, type),
          limit != nil,
          into: %{},
          do: {type, limit}
    end

    counts = limited.(made)
    {counts, Map.drop(limited.(given), Map.keys(counts))}
  end

  # A value enters a solve in one of three ways: an input gives it; a
  # rule or a fact builds it (a term in a head, built where the rule
  # derives or ahead of it, `Herbrand.Pass.Constructors.Hoist`; a term
  # of constants in a head or a fact, which is a fact of its
  # constructor's relation); or a rule writes it and only compares it
  # (a term of constants in a body, a computed term on a side of `!=`),
  # which is its id and no row. Equal ids are equal values
  # (`Herbrand.Values`, "Ids"), so no row is read to tell two values
  # apart, and a constructor's given rows are read only where the solve
  # needs the rows themselves: a rule takes a value of it apart and
  # reads a field, an output's column may hold one (the answer is read
  # back through them, and a later program is handed them), or its type
  # limits its values and the program builds a value of the type (they
  # are counted, the given with the built). A program that builds no
  # value of a limited type holds only the values of it that it is
  # given: it counts nothing, and whoever gives the rows answers for
  # their number (`Herbrand.Values.encode/2` does, from the boundary's
  # `uncounted`). A value the program only carries from an input to a
  # relation of its own is never looked up, and its constructor's rows
  # are not read at all.
  defp needed(given, lowered, flat, relations, schema, counts) do
    read =
      for {_index, statements} <- lowered,
          {:rule, _at, %IR.Rule{body: body}} <- statements,
          %IR.Atom{relation: {how, constructor}} when how in [:read, :built] <- Rule.atoms(body),
          into: %{},
          do: {constructor, true}

    written =
      for %IR.Output{relation: name} <- flat.statements,
          %IR.Relation{fields: fields} <- [relations[key(name)]],
          %IR.Field{type: type} <- fields,
          reached <- Schema.reached(schema, IR.column_type(type)),
          constructor <- Schema.constructors(schema, reached),
          into: %{},
          do: {constructor, true}

    Enum.filter(given, fn constructor ->
      is_map_key(read, constructor) or is_map_key(written, constructor) or
        is_map_key(counts, constructor.type)
    end)
  end

  defp usort(levels), do: levels |> Enum.uniq() |> Enum.sort()

  # The statements lowered: with every value that can be built ahead of
  # its rule built so, and again, for the constructors a recursion takes
  # apart alone, where that built one ahead for another.
  defp lower_program(statements, live, ctx, recursive) do
    first = lower_statements(statements, live, %{ctx | apart: :every})
    apart = apart(statements, first, recursive)

    if Enum.all?(hoisted_constructors(first), &MapSet.member?(apart, &1)),
      do: first,
      else: lower_statements(statements, live, %{ctx | apart: apart})
  end

  # Every statement lowered, each with its place in the program.
  defp lower_statements(statements, live, ctx) do
    {lowered, _helpers} =
      Enum.map_reduce(statements, 0, fn
        {%IR.Rule{} = rule, index}, helpers ->
          {made, helpers} = Rule.rule(rule, live, helpers, ctx)
          {{index, made}, helpers}

        {%IR.Fact{} = fact, index}, helpers ->
          {{index, Rule.fact(fact, live, ctx)}, helpers}

        {statement, index}, helpers ->
          {{index, [{:keep, statement}]}, helpers}
      end)

    lowered
  end

  # The constructors some recursion takes apart: those whose relation
  # is read by what a rule with its head in a recursion is lowered to
  # (the rule, and the relations made for its negated and counted
  # atoms). `Herbrand.Pass.Constructors.Hoist` builds a value ahead of
  # its rule for these alone.
  defp apart(statements, lowered, recursive) do
    for {{%IR.Rule{heads: heads}, index}, {index, made}} <- Enum.zip(statements, lowered),
        Enum.any?(heads, fn %IR.Atom{relation: head} -> recursive[key(head)] != nil end),
        {kind, _at, %IR.Rule{body: body}} when kind in [:rule, :hoisted] <- made,
        constructor <- read(body),
        into: MapSet.new(),
        do: constructor
  end

  defp read(body) when is_list(body), do: Enum.flat_map(body, &read/1)
  defp read(%IR.Atom{relation: {:read, constructor}}), do: [constructor]
  defp read(%IR.Atom{}), do: []
  defp read(%IR.Not{literal: literal}), do: read(literal)
  defp read(%IR.Or{alternatives: alternatives}), do: Enum.flat_map(alternatives, &read/1)

  defp read(%{left: left, right: right}),
    do: Enum.flat_map(IR.parts(left) ++ IR.parts(right) ++ [left, right], &read_expr/1)

  defp read_expr(%IR.Aggregate{body: body}), do: read(body)
  defp read_expr(_expr), do: []

  # The constructors of the values built ahead of their rules.
  defp hoisted_constructors(lowered) do
    for {_index, made} <- lowered,
        {:hoisted, _at, %IR.Rule{heads: [%IR.Atom{relation: {:build, constructor}}]}} <- made,
        uniq: true,
        do: constructor
  end
end
