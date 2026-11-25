defmodule Herbrand.Pass.Constructors.Plan do
  @moduledoc false

  # What the pass knows of a whole program before it writes a statement:
  # every statement lowered, and from those which levels build each
  # constructor's rows, which constructors an input gives, which terms
  # are only compared, and which types count their values. The lowered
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
  alias Herbrand.Values
  alias Herbrand.Values.Resolve
  alias Herbrand.Values.Schema

  @enforce_keys [
    :flat,
    :written,
    :schema,
    :relations,
    :live,
    :limits,
    :salt,
    :bits,
    :lowered,
    :builders,
    :given,
    :compared,
    :collide,
    :checked?,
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
    * `salt`, `bits` — how ids are computed
      (`t:Herbrand.Values.id_option/0`);
    * `lowered` — each statement's place in the program with what takes
      it (`t:Herbrand.Pass.Constructors.Lowering.entry/0`);
    * `builders` — the levels at which each constructor's rows are
      built: by a rule, by a fact, or given by an input (level 0);
    * `given` — the constructors whose given rows the solve reads;
    * `compared` — the constructors a rule writes a term of that it
      only compares and that has rows to be held apart from, and
      whether a rule compares two such terms with each other;
    * `collide` — the constructors whose rows the solve itself holds to
      one row for each id;
    * `checked?` — whether the given values are checked ahead of the
      solve (`t:Herbrand.Values.given_option/0`);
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
          salt: non_neg_integer(),
          bits: 1..64,
          lowered: [{non_neg_integer(), [Lowering.entry()]}],
          builders: Made.builders(),
          given: [Schema.constructor()],
          compared: %{Schema.constructor() => boolean()},
          collide: %{Schema.constructor() => true},
          checked?: boolean(),
          counts: %{String.t() => non_neg_integer()},
          uncounted: %{String.t() => non_neg_integer()},
          joined: [{String.t(), String.t()}],
          counted: %{String.t() => String.t()}
        }

  # The plan of a flat program, lowered with `opts`
  # (`t:Herbrand.Pass.Constructors.option/0`).
  @doc false
  @spec build(IR.Program.t(), [Values.id_option() | Values.given_option()], %{
          String.t() => String.t()
        }) :: t()
  def build(%IR.Program{} = flat, opts, written) do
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

    checked? =
      case Keyword.get(opts, :given, :unchecked) do
        :checked ->
          true

        :unchecked ->
          false

        other ->
          raise ArgumentError, "`given:` is `:checked` or `:unchecked`, not #{inspect(other)}"
      end

    {salt, bits} = Values.id_options!(opts)

    ctx = %Context{
      schema: schema,
      relations: relations,
      typing: typing(schema, relations),
      level: level,
      recursive: recursive,
      limits: for(%IR.Limit{relation: name} <- flat.statements, into: %{}, do: {key(name), true}),
      salt: salt,
      bits: bits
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

    compared = compared(lowered)

    {counts, uncounted} = counts(Map.keys(made), given, schema, checked?)

    # Given values that were checked ahead of the solve hold no two
    # under one id, so the solve reads a constructor's given rows only
    # where it needs the rows themselves (`needed/8`).
    given =
      if checked?,
        do: needed(given, made, compared, lowered, flat, relations, schema, counts),
        else: given

    # A given row is a row of level 0, as a fact's is.
    builders =
      Enum.reduce(given, builders, fn constructor, acc ->
        Map.update(acc, constructor, [0], &[0 | &1])
      end)

    builders = Map.new(builders, fn {constructor, levels} -> {constructor, usort(levels)} end)

    # A compared term is held apart from the rows of its constructor,
    # from another compared term where a rule compares two, and, a
    # list's cell, from the empty list. A term of a constructor that no
    # row is of, compared with values alone, has nothing to be held
    # apart from: no value it is compared with has its id's place.
    compared =
      Map.filter(compared, fn {constructor, mutual?} ->
        mutual? or is_map_key(builders, constructor) or constructor.name == Schema.cell()
      end)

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
      salt: ctx.salt,
      bits: ctx.bits,
      limits: ctx.limits,
      lowered: lowered,
      joined: joined,
      counted: counted,
      counts: counts,
      uncounted: uncounted,
      builders: builders,
      compared: compared,
      checked?: checked?,
      # The constructors whose rows are held to one row for each id by
      # the solve: all it holds, or, with its given rows checked ahead
      # of it, those it builds itself.
      collide: if(checked?, do: made, else: Map.new(builders, fn {c, _} -> {c, true} end))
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
  # values. It counts every limited type it holds a value of, or, with
  # its given values answered for ahead of it (`checked?`), those it
  # builds a value of. A program that builds none holds only the values
  # it is given, and whoever gives them answers for their number
  # (`Herbrand.Values.encode/2`).
  defp counts(made, given, schema, checked?) do
    limited = fn constructors ->
      for %{type: type} <- constructors,
          limit = Schema.bound(schema, type),
          limit != nil,
          into: %{},
          do: {type, limit}
    end

    if checked? do
      counts = limited.(made)
      {counts, Map.drop(limited.(given), Map.keys(counts))}
    else
      {limited.(made ++ given), %{}}
    end
  end

  # The constructors a rule writes a term of that it only compares, and
  # whether a rule compares two such terms with each other
  # (`Herbrand.Pass.Constructors.Rule`).
  defp compared(lowered) do
    for {_index, made} <- lowered, entry <- made, reduce: %{} do
      acc ->
        case entry do
          {:compared, constructor, _row} ->
            Map.put_new(acc, constructor, false)

          {:rule, _at, %IR.Rule{heads: [%IR.Atom{relation: {:compare, constructor}}]}} ->
            Map.put_new(acc, constructor, false)

          {:mutual, constructor} ->
            Map.put(acc, constructor, true)

          _other ->
            acc
        end
    end
  end

  # Lowered with `given: :checked`, a program takes it that the rows it
  # is given hold no two values of one type under one id: whoever gives
  # them has checked (`Herbrand.Values.encode/2` does, and answers the
  # collision itself). What that leaves the solve to do is less.
  #
  # A value enters a solve in one of three ways: an input gives it; a
  # rule or a fact builds it (a term in a head, built where the rule
  # derives or ahead of it, `Herbrand.Pass.Constructors.Hoist`; a term
  # of constants in a head or
  # a fact, which is a fact of its constructor's relation); or a rule
  # writes it and only compares it (a term of constants in a body, at
  # any depth of another term, in a positive, negated or counted atom
  # or on a side of `!=`; a computed term on a side of `!=`). Two values
  # under one id are confused wherever ids are compared: in a join of
  # two relations on a value, in a constructor's rows, in a comparison
  # with a written term. So what must hold is that no two values the
  # solve holds or compares share an id where one may be read as the
  # other, or that the solve says so. Pair by pair:
  #
  #   * two given values share none: they were checked;
  #   * two values of two constructors of a type share none: an id says
  #     its constructor (`Herbrand.Values.identify/3`);
  #   * a built value and another of its constructor, built or given:
  #     the collision rule over the constructor's relation, which holds
  #     the given rows and the built ones alike, finds the two rows;
  #   * a compared term and a value of its constructor, built or given:
  #     the term's row of `type__constructor__compared` and the value's
  #     row of the constructor's relation are found by the rule over
  #     the two (`Herbrand.Pass.Constructors.Statements`);
  #   * two compared terms meet only where a rule compares them with
  #     each other, and the rule over the compared relation alone finds
  #     those; two terms of constants are never compared by id
  #     (`Herbrand.Pass.Constructors.Settle`);
  #   * the empty list has no row and the id 0: a cell under it, given,
  #     built or compared, is found by its id.
  #
  # The third and the fourth need the given rows of every constructor
  # the program builds a value of or compares a term of, and of no
  # other. So a constructor's given rows are read only where the solve
  # needs the rows themselves: the program builds values of it or
  # compares a term of it, a rule takes a value of it apart and reads a
  # field, an output's column may hold one (the answer is read back
  # through them, and a later program is handed them), or its type
  # limits its values and the program builds a value of the type (they
  # are counted, the given with the built). A program that builds no
  # value of a limited type holds only the values of it that it is
  # given: it counts nothing, and whoever gives the rows answers for
  # their number as for their ids (`Herbrand.Values.encode/2` does,
  # from the boundary's `uncounted`). A value the program only
  # carries from an input to a relation of its own is never looked up,
  # and its constructor's rows are not read at all. A constructor with
  # no field has one value and nothing to hold apart, so a term of it
  # (`{:self}`) reads nothing, built or compared: its given row is read
  # only where an output may hold the value or the solve counts its
  # type's values.
  defp needed(given, made, compared, lowered, flat, relations, schema, counts) do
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
        (held?(constructor, made, compared) and Schema.columns(schema, constructor) != []) or
        is_map_key(counts, constructor.type)
    end)
  end

  # Whether the solve holds a value of the constructor that no input
  # gave it: one a rule or a fact builds, or a term a rule compares.
  defp held?(constructor, made, compared),
    do: is_map_key(made, constructor) or is_map_key(compared, constructor)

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
