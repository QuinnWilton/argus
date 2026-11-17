defmodule Herbrand.Pass.Constructors do
  @moduledoc false

  # Lowers union values and lists to ids and constructor relations, for an
  # engine that holds numbers and strings.
  #
  # A value is held as a 64-bit id computed from its contents
  # (`Herbrand.Values`), and each constructor is a relation of the values
  # built with it: the id, then the constructor's fields, records laid
  # flat (`Herbrand.Values.Schema`). So
  #
  #     type context :: canonical(function: symbol) | called(site: symbol, caller: context)
  #
  #     rule active({:called, site, context}, callee) do
  #       active(context, function)
  #       chain_call(function, site, callee)
  #     end
  #
  #     rule depth({:called, site, caller}, d + 1) do
  #       active({:called, site, caller}, _)
  #       depth(caller, d)
  #     end
  #
  # becomes
  #
  #     type context :: subtype(uint64)
  #     relation context__called(id: context, site: symbol, caller: context)
  #
  #     rule [active(called, callee), context__called(called, site, context)] do
  #       active(context, function)
  #       chain_call(function, site, callee)
  #       called = as(hash("context.called", site, context), context)
  #     end
  #
  #     rule depth(called, d + 1) do
  #       active(called, _)
  #       context__called(called, site, caller)
  #       depth(caller, d)
  #     end
  #
  # ## What a term becomes
  #
  #   * **Built**: a term in a head that the body does not spell. Its id is
  #     the hash of its constructor's tag and fields, and its
  #     constructor's row is derived too, for the term and for every
  #     term inside it: by a rule of its own, once for each row of the
  #     one body atom, outside the rule's recursion, that binds the
  #     term's variables (`hoist/3`), or, where no such atom binds them,
  #     by the rule itself, beside its own row. A term of constants has its id computed here, and its row
  #     is a fact of the constructor's relation: it is the same value
  #     whatever the rule binds, so nothing is joined to build it. A
  #     fact's terms are facts of the constructors' relations too.
  #   * **Taken apart**: a term as a positive atom's argument, or equal to
  #     a value the rule holds. It is an atom of the constructor's
  #     relation: a join. Every value a relation holds was built by a rule
  #     or a fact, so its rows are there.
  #   * **Re-spelled**: a term the body takes apart and the rule spells
  #     again, in its head, in a negated atom or in a comparison, is the
  #     one id.
  #   * **Only compared**: a term of constants as an atom's argument
  #     (positive, negated or counted) or inside a pattern, and any
  #     other term on a side of `!=`. It is its id, a constant, or its
  #     hash, and the rule reads no relation for it. No row holds it,
  #     so it is held apart from the values rows do hold by a relation
  #     of its own, `type__constructor__compared` ("Collisions",
  #     `held_apart/4`).
  #   * **Held apart**: a constructor's term with `_` in it on a side of
  #     `!=` says the other side is none the term spells. A union is
  #     closed, so that is a disjunction of matches (`unspelled/2`): the
  #     value is of another constructor, or of the term's own with one
  #     field apart from the term's. Nothing is negated. A variable is
  #     of another constructor where its id says so: an id of a union of
  #     several constructors carries its constructor's place in its low
  #     bits (`Herbrand.Values`), so the test is arithmetic on the id,
  #     `(as(s, uint64) band 15) != 0`, and reads no relation. A rule
  #     that holds three values apart is one rule of three tests.
  #   * **Only asked its constructor**: a union's term whose every field
  #     is `_`, taken apart, is the same test of the id with `=`. Of a
  #     type's only constructor it asks nothing, and is no literal.
  #   * **In a negated atom or an aggregate**, where an engine takes
  #     variables and constants: the atom is read through a relation made
  #     for it, `herbrand__where<n>`, which holds the atom's variables for
  #     the rows that match its terms.
  #
  # A variable that an equality gives a term for its value is the term,
  # wherever the variable stands.
  #
  # ## Constructor relations are split by level
  #
  # One relation for each constructor would be derived by every rule that
  # builds with it and read by every rule that takes its values apart,
  # and so would tie strata together that the program keeps apart:
  # a negation would stand inside its own recursion, which no engine
  # solves. So relations are given levels. A relation's level is the most
  # steps, on any path below it, that read a relation which must be
  # complete: a negation, an aggregate, or a read of a lattice relation
  # (or one with a preference) from outside the recursion that derives
  # it. A rule's level is its head's.
  #
  # A constructor's rows are built into one relation for each level that
  # builds any, `type__constructor__at<level>`, and a rule reads the
  # running union of the levels up to its own
  # (`type__constructor__upto<level>`). The union of every level is named
  # `type__constructor`, and where one level builds them all it is the
  # only relation there is. A rule at level `n` holds only values built
  # at or below `n`: its positive atoms read relations at or below it,
  # and a relation's values are built by its own rules or copied from
  # what those read. So the union it reads has the row of every value it
  # can hold. The union may hold more rows, built by rules that come
  # later in the same level; a constructor's relation is a function of
  # its id, so they change no answer. Every edge the lowering adds runs
  # inside a level or upward, and no read that needs a complete relation
  # runs inside a level, so the lowered program is stratified as the
  # written one is, and a recursion that a level's unions join up reads
  # its lattices only as the written program's recursions do.
  #
  # A lattice read from outside its recursion counts as a step because a
  # rule there reads the lattice's final values in ways a rule inside may
  # not (`H042`): into a plain column, by `=`, into a term. Were a
  # constructor's relation to draw such a rule into the recursion, the
  # lowered program would be one the checker refuses, read by rounds that
  # see values which are not final. With the step it is a program the
  # checker accepts whenever the written one is.
  #
  # ## Rules no output depends on
  #
  # A rule that holds a term and whose head no output depends on is left
  # out: an engine does not run it, and its constructor rows would make
  # the engine read what the written program never reads. Any other rule
  # no output depends on is kept as written.
  #
  # ## Values an input gives
  #
  # An input with a column of a union or list type holds ids, as an
  # output does. Each constructor such a column's type reaches has an
  # input of its own, `type__constructor__given`, with the constructor's
  # relation's columns, and its rows are rows of the constructor's
  # relation at level 0, beside those the facts build. Whoever gives the
  # solve its inputs gives these too (`Herbrand.Values.encode/2`): a row
  # for each value that stands, at any depth, in an input's row. A given
  # value and one a rule builds from the same contents are then one row
  # under one id, and every rule that takes a value apart finds a given
  # one as it finds a built one.
  #
  # Only an input some output depends on counts: the rows of any other
  # are not read, and its values are given no rows.
  #
  # ## Collisions
  #
  # Two values with one id are two rows of a constructor's relation with
  # one id: an id says its constructor, so rows of two constructors of
  # one type share none. A given row is a row
  # of the constructor's relation as a built one is, so two given values,
  # or a given one and a built one, are found as two built ones are. The pass derives
  # `herbrand__collision(type)` for each such type, an output: a solve
  # that answers a row of it has no other answer
  # (`Herbrand.Values.decode/2`), and the program is lowered again with
  # another salt.
  #
  # A term that is only compared is never built, and is a value the
  # solve holds all the same: its id is compared with the ids of values
  # in rows, and under the id of another value of its constructor a
  # rule would read that value as the term. Its id and columns are a row
  # of `type__constructor__compared` (a fact for a term of constants, a
  # rule of the body that binds it for a computed one), and the type
  # collides where such a row and a row of the constructor share an id
  # and differ in a column, where two such rows do that a rule compares
  # with each other, or where a list's cell that is compared has the
  # empty list's id. Nothing else reads that relation: no output writes
  # it, no limit counts it, and the constructor's own relation has no
  # row more.
  #
  # Lowered with `given: :checked` a program leaves two given values
  # under one id to whoever gives them, reads a constructor's given rows
  # only where it needs the rows, and holds to one row for each id only
  # the constructors it builds values of (`needed/8`); a constructor it
  # compares a term of has its given rows read, and they are held
  # against the term. One that builds none and compares none has no
  # collision output.
  #
  # ## Bounds
  #
  # A list type's `max:` and a type's `limit:` make a solve answer that a
  # bound was reached where it would build a list too long or a value too
  # many (`docs/herbrand/semantics.md`, "Bounds").
  #
  # A list of a type with a `max:` carries its length in the low byte of
  # its id (`Herbrand.Values`), so the length of the list a rule is about
  # to build is its tail's id's low byte and one more, with no relation
  # read. The rule builds the list where that is within the bound, and a
  # second rule of the same body derives `herbrand__bound(type)`, an
  # output, where it is past it:
  #
  #     rule [path(b, list), names__cons(list, a, seen)] do
  #       path(a, seen)
  #       edge(a, b)
  #       length = (as(seen, uint64) band 255) + 1
  #       length <= 3
  #       list = as((hash("names", a, seen) band 0xFFFFFFFFFFFFFF00) bor length, names)
  #     end
  #
  #     rule herbrand__bound("names") do
  #       path(a, seen)
  #       edge(a, b)
  #       length = (as(seen, uint64) band 255) + 1
  #       length > 3
  #     end
  #
  # Nothing longer is ever built, so a recursion that would lengthen a
  # list for ever ends. A length the pass can tell (the tail is a list of
  # constants, or one the rule builds) is tested here, and an engine is
  # asked nothing.
  #
  # A type's `limit:` is a limit on `type__ids`, which holds every value
  # of every constructor of the type, given ones with built ones. A
  # program lowered with `given: :checked` that builds no value of the
  # type has no such relation: it holds only given values of it, and
  # their number is answered for with their ids, ahead of the solve
  # (`needed/8`). A given
  # list longer than its type's `max:` is refused where the inputs are
  # encoded (`Herbrand.Values.encode/2`), since no id says its length. That relation is complete only
  # after the rules that build the values are, so it stops no recursion.
  # A value of such a type that a rule builds while reading its own
  # recursion is therefore built by a rule of its own and read back by
  # the rule that holds it, which puts the constructor's relation inside
  # the recursion, and that relation is held to the limit too: an engine
  # counts it as it grows, and stops. Either stop is read back as the
  # type (`lowered/2`, `Herbrand.Lowered.stop/2`).
  #
  # Two values under one id make a solve derive rows the definition
  # does not, and what those rows build would be counted: the limit
  # would be the answer where the definition is within it. `type__ids`
  # therefore holds nothing in a solve that finds a collision
  # (`counted/4`), so that solve ends and answers the collision. The
  # relation a recursion builds into cannot wait for that answer, and
  # neither can a relation's own limit: an engine counts both as it
  # solves. A solve stopped at either ends its recursions where they
  # are and writes what it holds, the collisions among it, and the stop
  # is read with them (`Herbrand.FlowLog.answer/2`). That reading needs
  # the collisions derived outside any recursion: one that began after
  # the stop holds its first round only, and would miss a collision
  # among rows that are there. `Herbrand.Pass.lower/3` holds the
  # lowered program to it.
  #
  # The values counted are those of rows a rule derives. So in a rule
  # that builds a value of a type with a bound, a head's computed value
  # is computed in the body, where having none holds back the value's
  # row with the head's; and a term of constants of a type with a limit
  # is a head of its rule, built where the body holds, and no fact.
  #
  # A rule the pass leaves out (it matches a constructor nothing builds)
  # was a rule of its head's relation, and a relation is held to its
  # limit only when a rule derives it. Where the relation has a limit it
  # keeps a rule that derives nothing: its rows, from its rows.
  #
  # ## Outputs
  #
  # An output with a column of a union or list type holds ids. The pass
  # makes an output of each constructor relation those types reach, and
  # The boundary says which, so that an answer is read back as values.
  #
  # ## Components
  #
  # A program with components is instantiated first, its instances'
  # relations named with `__` for the dot (`walk__reaches`), since levels
  # are of the whole program. The boundary keeps the names.

  @behaviour Herbrand.Pass

  alias Herbrand.Check.Normal
  alias Herbrand.FlowLog.Names
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Pass.Instantiate
  alias Herbrand.Values
  alias Herbrand.Values.Boundary
  alias Herbrand.Values.Resolve
  alias Herbrand.Values.Schema

  @collision "herbrand__collision"
  @bound "herbrand__bound"

  @typedoc """
  Options: how ids are computed (`t:Herbrand.Values.id_option/0`), and
  whether the values a solve is given are checked before it
  (`t:Herbrand.Values.given_option/0`).
  """
  @type option :: Values.id_option() | Values.given_option()

  @impl true
  def feature, do: :constructors

  @impl true
  def used?(%IR.Program{statements: statements}), do: Enum.any?(statements, &uses?/1)

  defp uses?(%IR.TypeDecl{} = decl), do: Schema.declares?(decl)
  defp uses?(%IR.Component{body: body}), do: Enum.any?(body, &uses?/1)
  defp uses?(_other), do: false

  @doc "The name of the output that holds the types in which two values share an id."
  @spec collision() :: String.t()
  def collision, do: @collision

  @doc "The name of the output that holds the list types a rule would have built past their bound."
  @spec bound() :: String.t()
  def bound, do: @bound

  @impl true
  def lower(%IR.Program{} = program) do
    %{program: lowered, sources: sources} = lowered(program, [])
    {lowered, sources}
  end

  @typedoc """
  What one run of the pass answers:

    * `program`, `sources` — the program with no union or list type,
      and where each of its statements came from: what an instance of a
      component declares or derives came from the statement that made
      the instance (`Herbrand.Pass.Instantiate.traced!/2`);
    * `boundary` — what reads the lowered program's answer back as the
      written program's (`Herbrand.Values.decode/2`) and writes the
      written program's inputs as the lowered program's
      (`Herbrand.Values.encode/2`);
    * `counted` — the type whose values each relation the pass holds to
      a type's `limit:` counts, by the relation's name in lower case.
  """
  @type lowered :: %{
          program: IR.Program.t(),
          sources: Pass.sources(),
          boundary: Boundary.t(),
          counted: %{String.t() => String.t()}
        }

  @doc """
  The program lowered, with everything a reader of its solve needs
  (`t:lowered/0`), from one plan. Raises `Herbrand.Pass.Error` for a
  program `Herbrand.Check` refuses.
  """
  @spec lowered(IR.Program.t(), [option()]) :: lowered()
  def lowered(%IR.Program{} = program, opts) do
    plan = plan(program, opts)
    {statements, sources} = plan |> statements() |> Enum.unzip()

    %{
      program: %IR.Program{statements: statements},
      sources: Enum.map(sources, &elem(plan.placed, &1)),
      boundary: boundary(plan),
      counted: plan.counted
    }
  end

  defp boundary(plan) do
    schema = plan.schema

    outputs =
      for %IR.Output{relation: name} <- plan.flat.statements, into: %{} do
        %IR.Relation{fields: fields} = Map.fetch!(plan.relations, key(name))
        {Map.get(plan.written, name, name), {name, Enum.map(fields, &plain(&1.type))}}
      end

    reached =
      for {_written, {_name, types}} <- outputs,
          type <- types,
          name <- Schema.reached(schema, type),
          uniq: true,
          do: name

    inputs =
      for %IR.Input{relation: name} <- plan.flat.statements,
          %IR.Relation{fields: fields} <- [plan.relations[key(name)]],
          types = Enum.map(fields, &plain(&1.type)),
          Enum.any?(types, &Schema.holds?(schema, &1)),
          into: %{} do
        {Map.get(plan.written, name, name), {name, types, is_map_key(plan.live, key(name))}}
      end

    %Boundary{
      schema: schema,
      inputs: inputs,
      given: Map.new(plan.given, fn constructor -> {constructor, given(constructor)} end),
      salt: plan.salt,
      bits: plan.bits,
      outputs: outputs,
      constructors:
        Map.new(reached, fn type ->
          {type,
           for constructor <- Schema.constructors(schema, type) do
             %{constructor: constructor, relation: final(plan, constructor)}
           end}
        end),
      collision: if(collides?(plan), do: @collision),
      bound: if(reached?(plan), do: @bound),
      limited: Map.new(plan.joined ++ counted_types(plan)),
      uncounted: plan.uncounted,
      checked: plan.checked?
    }
  end

  # ---------------------------------------------------------------------------
  # The plan: levels, every rule lowered, and which levels build what
  # ---------------------------------------------------------------------------

  defp plan(program, opts) do
    {flat, placed, written} = flat(program)
    # A term of a name two unions declare says which it is of.
    flat = Resolve.program(flat)
    schema = Schema.new(flat)

    relations =
      for %IR.Relation{name: name} = relation <- flat.statements, into: %{} do
        {key(name), relation}
      end

    {live, level, recursive} = levels(flat, relations)

    # The constructors an input's rows may hold values of: those the
    # value columns of an input some output depends on reach.
    given =
      for %IR.Input{relation: name} <- flat.statements,
          is_map_key(live, key(name)),
          %IR.Relation{fields: fields} <- [relations[key(name)]],
          %IR.Field{type: type} <- fields,
          reached <- Schema.reached(schema, plain(type)),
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

    ctx = %{
      schema: schema,
      relations: relations,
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

    %{
      flat: flat,
      placed: placed,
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

  # The types whose values the solve counts against their `limit:`,
  # each with its limit, and those it leaves to whoever gives it its
  # values. It counts every limited type it holds a value of, or, with
  # its given values answered for ahead of it (`checked?`), those it
  # builds a value of. A program that builds none holds only the values
  # it is given, and whoever gives them answers for their number
  # (`Herbrand.Values.encode/2`).
  defp counts(made, given, schema, checked?) do
    limited = fn constructors ->
      for %{type: type} <- constructors,
          limit = Schema.limit(schema, type),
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
  # (`compared/3`).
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

  # ---------------------------------------------------------------------------
  # Given values checked ahead of the solve
  # ---------------------------------------------------------------------------

  # Lowered with `given: :checked`, a program takes it that the rows it
  # is given hold no two values of one type under one id: whoever gives
  # them has checked (`Herbrand.Values.encode/2` does, and answers the
  # collision itself). What that leaves the solve to do is less.
  #
  # A value enters a solve in one of three ways: an input gives it; a
  # rule or a fact builds it (a term in a head, built where the rule
  # derives or ahead of it, `hoist/3`; a term of constants in a head or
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
  #     the two (`compared_collisions/3`);
  #   * two compared terms meet only where a rule compares them with
  #     each other, and the rule over the compared relation alone finds
  #     those; two terms of constants are never compared by id
  #     (`split/2`);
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
          %IR.Atom{relation: {how, constructor}} when how in [:read, :built] <- atoms(body),
          into: %{},
          do: {constructor, true}

    written =
      for %IR.Output{relation: name} <- flat.statements,
          %IR.Relation{fields: fields} <- [relations[key(name)]],
          %IR.Field{type: type} <- fields,
          reached <- Schema.reached(schema, plain(type)),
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

  # Whether anything derives the output of bounds reached: a rule or a
  # fact that would build a list past its type's `max:`, or the rule
  # that reads the count of a type that limits its values (`counted/4`).
  defp reached?(plan) do
    counted_types(plan) != [] or
      Enum.any?(plan.lowered, fn {_index, made} ->
        Enum.any?(made, fn
          {:reached, _type} -> true
          {:rule, _at, %IR.Rule{heads: [%IR.Atom{relation: @bound}]}} -> true
          _other -> false
        end)
      end)
  end

  defp ids(type), do: "#{key(type)}__ids"

  defp usort(levels), do: levels |> Enum.uniq() |> Enum.sort()

  # The program without components, the statement of the program as
  # given that each of its statements came from, and the names its
  # instances' relations had with a dot.
  defp flat(program) do
    if Instantiate.used?(program) do
      dotted = Instantiate.run!(program)
      {flat, sources} = Instantiate.traced!(program, separator: "__")

      written =
        for {%IR.Relation{name: name}, %IR.Relation{name: with_dot}} <-
              Enum.zip(relations(flat), relations(dotted)),
            name != with_dot,
            into: %{},
            do: {name, with_dot}

      {flat, List.to_tuple(sources), written}
    else
      {program, List.to_tuple(Enum.to_list(0..(length(program.statements) - 1)//1)), %{}}
    end
  end

  defp relations(%IR.Program{statements: statements}),
    do: for(%IR.Relation{} = relation <- statements, do: relation)

  defp key(name), do: String.downcase(name)

  defp plain({kind, type}) when kind in [:min, :max, :witness], do: type
  defp plain(type), do: type

  # The statements lowered: with every value that can be built ahead of
  # its rule built so, and again, for the constructors a recursion takes
  # apart alone, where that built one ahead for another.
  defp lower_program(statements, live, ctx, recursive) do
    first = lower_statements(statements, live, Map.put(ctx, :apart, :every))
    apart = apart(statements, first, recursive)

    if Enum.all?(hoisted_constructors(first), &MapSet.member?(apart, &1)),
      do: first,
      else: lower_statements(statements, live, Map.put(ctx, :apart, apart))
  end

  # Every statement lowered, each with its place in the program.
  defp lower_statements(statements, live, ctx) do
    {lowered, _helpers} =
      Enum.map_reduce(statements, 0, fn
        {%IR.Rule{} = rule, index}, helpers ->
          {made, helpers} = rule(rule, live, helpers, ctx)
          {{index, made}, helpers}

        {%IR.Fact{} = fact, index}, helpers ->
          {{index, fact(fact, live, ctx)}, helpers}

        {statement, index}, helpers ->
          {{index, [{:keep, statement}]}, helpers}
      end)

    lowered
  end

  # The constructors some recursion takes apart: those whose relation
  # is read by what a rule with its head in a recursion is lowered to
  # (the rule, and the relations made for its negated and counted
  # atoms). `hoist/3` builds a value ahead of its rule for these alone.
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

  # ---------------------------------------------------------------------------
  # Levels
  # ---------------------------------------------------------------------------

  # The relations an output depends on, and each one's level.
  defp levels(%IR.Program{statements: statements}, relations) do
    edges =
      for %IR.Rule{heads: heads, body: body} <- statements,
          reads = body |> IR.body_references() |> Enum.map(fn {how, r} -> {how, key(r)} end),
          %IR.Atom{relation: head} <- heads,
          reduce: %{} do
        acc -> Map.update(acc, key(head), reads, &(reads ++ &1))
      end

    live = reach(for(%IR.Output{relation: name} <- statements, do: key(name)), edges, %{})
    components = components(Map.keys(live), edges)

    of =
      for {members, at} <- Enum.with_index(components),
          member <- members,
          into: %{},
          do: {member, at}

    complete? = fn read -> settles?(relations[read]) end

    # Components come dependencies first, so a read's level is known.
    level =
      Enum.reduce(components, %{}, fn members, level ->
        own = of[hd(members)]

        steps =
          for member <- members,
              {how, read} <- Map.get(edges, member, []),
              is_map_key(of, read) do
            outside? = of[read] != own
            step? = how != :positive or (outside? and complete?.(read))

            if step? and not outside? do
              raise Herbrand.Pass.Error,
                    "`#{member}` reads `#{read}` in a negation or an aggregate inside its own " <>
                      "recursion: the program does not check (`Herbrand.Check`)"
            end

            if outside?, do: Map.fetch!(level, read) + if(step?, do: 1, else: 0), else: 0
          end

        at = Enum.max([0 | steps])
        Enum.reduce(members, level, &Map.put(&2, &1, at))
      end)

    {live, level, recursions(components, edges, of)}
  end

  # The relations in a recursion, each with its component: one that
  # reads itself, at once or through others.
  defp recursions(components, edges, of) do
    for members <- components,
        match?([_, _ | _], members) or
          Enum.any?(Map.get(edges, hd(members), []), fn {_how, read} -> read == hd(members) end),
        member <- members,
        into: %{},
        do: {member, of[member]}
  end

  defp reach([], _edges, seen), do: seen
  defp reach([node | rest], edges, seen) when is_map_key(seen, node), do: reach(rest, edges, seen)

  defp reach([node | rest], edges, seen) do
    next = for {_how, read} <- Map.get(edges, node, []), do: read
    reach(next ++ rest, edges, Map.put(seen, node, true))
  end

  # Tarjan's algorithm: the strongly connected components, each after
  # every component it reads.
  defp components(nodes, edges) do
    state = %{index: 0, stack: [], on: %{}, indexes: %{}, low: %{}, found: []}

    nodes
    |> Enum.sort()
    |> Enum.reduce(state, fn node, state ->
      if is_map_key(state.indexes, node), do: state, else: connect(node, edges, state)
    end)
    |> Map.fetch!(:found)
    |> Enum.reverse()
  end

  defp connect(node, edges, state) do
    state = %{
      state
      | index: state.index + 1,
        indexes: Map.put(state.indexes, node, state.index),
        low: Map.put(state.low, node, state.index),
        stack: [node | state.stack],
        on: Map.put(state.on, node, true)
    }

    state =
      edges
      |> Map.get(node, [])
      |> Enum.reduce(state, fn {_how, read}, state ->
        cond do
          not is_map_key(state.indexes, read) ->
            state = connect(read, edges, state)
            lowest(state, node, state.low[read])

          is_map_key(state.on, read) ->
            lowest(state, node, state.indexes[read])

          true ->
            state
        end
      end)

    if state.low[node] == state.indexes[node] do
      {members, [^node | stack]} = Enum.split_while(state.stack, &(&1 != node))
      members = [node | members]
      %{state | stack: stack, on: Map.drop(state.on, members), found: [members | state.found]}
    else
      state
    end
  end

  defp lowest(state, node, low), do: %{state | low: Map.update!(state.low, node, &min(&1, low))}

  # ---------------------------------------------------------------------------
  # Facts
  # ---------------------------------------------------------------------------

  defp fact(%IR.Fact{relation: relation, args: args} = fact, live, ctx) do
    if is_list(args) and Enum.any?(args, &IR.holds_term?/1) do
      %IR.Relation{fields: fields} = Map.fetch!(ctx.relations, key(relation))
      state = state(%IR.Rule{heads: [%IR.Atom{relation: relation, args: []}], body: []}, 0, ctx)

      {args, state} =
        args
        |> Enum.zip(fields)
        |> Enum.map_reduce(state, fn {arg, field}, state ->
          value(arg, plain(field.type), :build, state)
        end)

      built = if is_map_key(live, key(relation)), do: Enum.reverse(state.facts), else: []

      [{:keep, %{fact | args: args}} | built]
    else
      [{:keep, fact}]
    end
  end

  # ---------------------------------------------------------------------------
  # Rules
  # ---------------------------------------------------------------------------

  defp rule(%IR.Rule{heads: heads, body: body} = rule, live, helpers, ctx) do
    cond do
      not holds_term?(rule) ->
        {[{:keep, rule}], helpers}

      not Enum.any?(heads, &is_map_key(live, key(&1.relation))) ->
        {[], helpers}

      true ->
        for %IR.Atom{args: {:named, _}} <- heads ++ atoms(body) do
          raise Herbrand.Pass.Error,
                "an atom names its arguments; a pass lowers a linked program (`Herbrand.Link`)"
        end

        case rule |> unspelled(ctx.schema) |> Pass.conjunctive() do
          # A value held apart from a term that spells every value of
          # its type: the rule derives nothing.
          [] ->
            {Enum.flat_map(heads, &held(&1.relation, ctx)), helpers}

          conjunctions ->
            conjunctions
            |> Enum.filter(fn %IR.Rule{heads: [head]} -> is_map_key(live, key(head.relation)) end)
            |> Enum.flat_map_reduce(helpers, fn conjunctive, helpers ->
              at = Map.fetch!(ctx.level, key(hd(conjunctive.heads).relation))
              conjunction(conjunctive, at, helpers, ctx)
            end)
        end
    end
  end

  # ---------------------------------------------------------------------------
  # A value that is none a term spells
  # ---------------------------------------------------------------------------

  # `value != term`, where the term holds `_` (`Normal.apart?/2`), holds
  # where the value is none the term spells. A union is closed, so that
  # is one of a few ways to be some other value, each a match: the value
  # is of another constructor of the term's type, or of the term's own
  # with one field apart from what the term gives it. The comparison is
  # the disjunction of them, and what is left is terms taken apart, as
  # any are. Nothing is negated, so the test stands inside a recursion.
  #
  #     s != {:param, _}       s = {:result, _} or s = {:load, _} or ...
  #     s != {:part, site, _}  s = {:alloc, _} or ... or (s = {:part, site1, _} and site1 != site)
  defp unspelled(%IR.Rule{body: body} = rule, schema) do
    {body, _taken} = unspelled_body(body, rule, [], schema)
    %{rule | body: body}
  end

  defp unspelled_body(body, rule, taken, schema) do
    Enum.map_reduce(body, taken, fn
      %IR.Or{alternatives: alternatives} = disjunction, taken ->
        {alternatives, taken} =
          Enum.map_reduce(alternatives, taken, &unspelled_body(&1, rule, &2, schema))

        {%{disjunction | alternatives: alternatives}, taken}

      %IR.Compare{op: :ne, left: left, right: right} = compare, taken ->
        cond do
          Normal.apart?(left, right) -> unspelled(left, right, rule, taken, schema)
          Normal.apart?(right, left) -> unspelled(right, left, rule, taken, schema)
          true -> {compare, taken}
        end

      literal, taken ->
        {literal, taken}
    end)
  end

  defp unspelled(value, pattern, rule, taken, schema) do
    name = Pass.fresh("apart", rule, taken)
    field = %IR.Var{name: name}

    alternatives =
      for {spelled, given} <- ways(value, pattern, field, schema) do
        match =
          case spelled do
            {:other, tag} -> %IR.Atom{relation: {:other, tag}, args: [value]}
            term -> %IR.Compare{op: :eq, left: value, right: term}
          end

        if given == nil,
          do: [match],
          else: [match, %IR.Compare{op: :ne, left: field, right: given}]
      end

    {%IR.Or{alternatives: alternatives}, [name | taken]}
  end

  # The ways `value` is none the pattern spells. A variable held apart
  # from a constructor's term is of another constructor in one way,
  # whichever that is: its id says so (`{:other, tag}`, which stands in
  # the body as an atom of the variable until the rule's equalities are
  # settled, `others/2`, and is then a test of the id, `tagged/3`). Any
  # other value is matched with each of them in turn.
  defp ways(%IR.Var{}, %IR.Construct{args: args} = term, field, schema) do
    case Schema.constructor(schema, term) do
      {:ok, %{fields: fields} = constructor} when length(fields) == length(args) ->
        others =
          case Schema.tag(schema, constructor) do
            nil -> []
            tag -> [{{:other, tag}, nil}]
          end

        others ++ within(args, field, schema, &%{term | args: &1})

      _other ->
        other(term, field, schema)
    end
  end

  defp ways(_value, pattern, field, schema), do: other(pattern, field, schema)

  # Each way to be a value the pattern does not spell: a term that
  # matches such values, and, where the term reads one field into
  # `field`, what that field must differ from.
  defp other(%IR.Wildcard{}, _field, _schema), do: []

  defp other(%IR.Construct{constructor: name, args: args} = term, field, schema) do
    case Schema.constructor(schema, term) do
      {:ok, %{type: type, fields: fields}} when length(fields) == length(args) ->
        others =
          for %{name: other, fields: fields} <- Schema.constructors(schema, type),
              String.downcase(other) != String.downcase(name) do
            # Of the term's own union, which it says where another
            # union has a constructor of its name: the term's own name
            # may be one union's alone (`wrap`) and this one two's.
            said = if match?([_, _ | _], Schema.declaring(schema, other)), do: type

            {%IR.Construct{
               constructor: other,
               args: Enum.map(fields, fn _ -> %IR.Wildcard{} end),
               type: said
             }, nil}
          end

        others ++ within(args, field, schema, &%{term | args: &1})

      _other ->
        raise Herbrand.Pass.Error,
              "`:#{name}` is no constructor of #{length(args)} fields: the program does not " <>
                "check (`Herbrand.Check`, H101)"
    end
  end

  defp other(%IR.Tuple{elements: elements} = tuple, field, schema),
    do: within(elements, field, schema, &%{tuple | elements: &1})

  defp other(given, field, _schema), do: [{field, given}]

  # The ways one part differs, each with every other part left open.
  defp within(parts, field, schema, put) do
    open = Enum.map(parts, fn _ -> %IR.Wildcard{} end)

    for {part, at} <- Enum.with_index(parts),
        {spelled, given} <- other(part, field, schema) do
      {put.(List.replace_at(open, at, spelled)), given}
    end
  end

  defp atoms(literals) do
    Enum.flat_map(literals, fn
      %IR.Atom{} = atom -> [atom]
      %IR.Not{literal: %IR.Atom{} = atom} -> [atom]
      %IR.Or{alternatives: alternatives} -> Enum.flat_map(alternatives, &atoms/1)
      _other -> []
    end)
  end

  defp holds_term?(%IR.Rule{heads: heads, body: body}),
    do: Enum.any?(heads, &literal_holds?/1) or Enum.any?(body, &literal_holds?/1)

  defp literal_holds?(%IR.Atom{args: args}), do: args |> IR.values() |> Enum.any?(&expr_holds?/1)
  defp literal_holds?(%IR.Not{literal: literal}), do: literal_holds?(literal)

  defp literal_holds?(%IR.Or{alternatives: alternatives}),
    do: Enum.any?(alternatives, fn literals -> Enum.any?(literals, &literal_holds?/1) end)

  defp literal_holds?(%{left: left, right: right}), do: expr_holds?(left) or expr_holds?(right)

  defp expr_holds?(%IR.Aggregate{target: target, body: body}),
    do: (target != nil and expr_holds?(target)) or Enum.any?(body, &literal_holds?/1)

  defp expr_holds?(expr), do: IR.term?(expr) or Enum.any?(IR.parts(expr), &expr_holds?/1)

  # What one rule is lowered with: the names it has given out, each
  # variable's type where it matters, the id of each term it has taken
  # apart or built, and what it adds to the body and the heads.
  defp state(rule, helpers, ctx) do
    %{
      rule: rule,
      taken: [],
      types: %{},
      memo: %{},
      extra: [],
      pending: [],
      heads: [],
      joined: [],
      bounds: [],
      strict?: false,
      over?: false,
      lengths: %{},
      fact?: rule.body == [],
      facts: [],
      made: [],
      compared: [],
      mutual: [],
      apart: [],
      helpers: helpers,
      ctx: ctx
    }
  end

  # A rule of one head and one conjunction: the rules that take its
  # place, each with its level, and the relations made for its negated
  # and counted atoms.
  defp conjunction(%IR.Rule{} = rule, at, helpers, ctx) do
    case rule |> settle(ctx.schema) |> others(ctx.schema) do
      :never ->
        {held(hd(rule.heads).relation, ctx), helpers}

      %IR.Rule{heads: [head], body: body} = rule ->
        state = types(body, state(rule, helpers, ctx))
        {first, state} = matches(body, state)
        # What the terms gave types to may give more, through equalities.
        state = carry(body, state)
        {second, state} = Enum.map_reduce(Enum.with_index(body), state, &tested(&1, first, &2))

        %IR.Relation{fields: fields} = Map.fetch!(ctx.relations, key(head.relation))

        {args, state} =
          head.args
          |> Enum.zip(fields)
          |> Enum.map_reduce(state, fn {arg, field}, state ->
            {arg, state} = counted(arg, state)
            value(arg, plain(field.type), :build, state)
          end)

        # A value of a type with a bound is built when the rule derives
        # its row, and no sooner: a head's computed value that has none
        # for a binding must hold back the value's row as it holds back
        # the head's, so it is computed in the body.
        {args, state} =
          if state.strict?, do: Enum.map_reduce(args, state, &computed/2), else: {args, state}

        body = Enum.concat(second) ++ Enum.reverse(state.extra)

        # A value of a type with a limit, built in a recursion, is
        # built by a rule of its own and read back by the rule that
        # holds it: its constructor's relation is then inside the
        # recursion, where an engine counts it as it grows.
        {building, joined} =
          case Enum.reverse(state.joined) do
            [] ->
              {[], []}

            heads ->
              {[{:rule, at, unnamed(%IR.Rule{heads: heads, body: body})}],
               Enum.map(heads, fn %IR.Atom{relation: {:build, constructor}} = built ->
                 %{built | relation: {:built, constructor}}
               end)}
          end

        {hoisted, heads} = hoist(Enum.reverse(state.heads), body, state)

        lowered = %{
          rule
          | heads: [%{head | args: args} | heads],
            body: body ++ joined
        }

        # A rule that would build a list its type has no room for
        # builds nothing: what is left of it says the bound is reached.
        rules =
          if state.over?,
            do: held(head.relation, ctx),
            else: hoisted ++ building ++ [{:rule, at, unnamed(lowered)}]

        # A compared term is held apart wherever the body is read: by
        # the rule, and by what says a bound was reached in its place.
        {Enum.reverse(state.made) ++
           Enum.reverse(state.facts) ++
           past(body, Enum.reverse(state.bounds), at, state) ++
           rules ++ compared(body, at, state), state.helpers}
    end
  end

  # ---------------------------------------------------------------------------
  # Values built once for each row of the atom that binds them
  # ---------------------------------------------------------------------------

  # A rule that builds a value derives the constructor's row beside its
  # own, once for every derivation. In a recursion that puts the
  # constructor's relation inside the recursion too: every rule there
  # that takes such a value apart joins a relation that is still
  # growing, round after round. Where one positive atom of the body,
  # outside that recursion, binds every variable of the term, the value
  # is the same for every derivation that shares that atom's row, so it
  # is built once for each row of the atom, by a rule of its own at the
  # atom's level, and the rule that holds it only computes the id:
  #
  #     rule reaches(f, {:result, c}, x) do      source__result(id, call) :-
  #       call_result(c, f, g)                     call_result(call, _, _),
  #       returns(g, x)                            id = as(hash("source.result", call) ..., source).
  #     end
  #                                              reaches(f, result, x) :-
  #                                                call_result(c, f, g),
  #                                                returns(g, x),
  #                                                result = as(hash("source.result", c) ..., source).
  #
  # Of several atoms that bind the term's variables the one at the
  # lowest level builds it. Two rules that build one constructor's
  # values from one atom's rows are served by one rule. Two kinds of
  # atom bind nothing for this, and a term only they bind is built
  # where its rule derives:
  #
  #   * an atom of the recursion the rule's head is in. Its rows are as
  #     many as the recursion derives, each would be hashed again to
  #     build the same few values, and the constructor's relation would
  #     be no further outside the recursion than the rule's own head
  #     puts it;
  #   * an atom of a lattice relation, or of one with a preference. Its
  #     rows are final only after its recursion, and a value built from
  #     them at its level would be read by rounds that see rows which
  #     are not (`levels/2`, "complete").
  #
  # That builds the value for rows of the atom the rest of the body may
  # not hold. A constructor's relation is a function of its id, read
  # only by an id some relation's row holds, so a row no relation's
  # value stands for changes no answer (`docs/herbrand/semantics.md`,
  # "Identity"). Such a row is counted where values are counted, so a
  # type with a `limit:` and a list are built where the rule derives,
  # as before; and it may share an id with another value, which the
  # solve says as it says any collision.
  #
  # It is done only for a constructor some recursion takes apart: one
  # whose relation a rule with its head in a recursion reads
  # (`apart/3`). For any other constructor nothing joins the relation
  # while it grows, so a value built ahead buys nothing, and it costs a
  # row for every row of the binding atom where the rules derive few
  # (a site built from every call of a program, for the handful a
  # finding points at): such a value is built where its rule derives,
  # the constructor's row beside the rule's own. A test of a value's
  # constructor alone (`{:result, _}`) reads the id and no relation,
  # and takes nothing apart.
  #
  # The heads that build a value, split: the rules that build one ahead
  # of the rule, each with its level, and the heads the rule keeps.
  defp hoist(heads, body, state) do
    {hoisted, kept} =
      Enum.reduce(heads, {[], []}, fn head, {hoisted, kept} ->
        case hoisted(head, body, state) do
          nil -> {hoisted, [head | kept]}
          ahead -> {[ahead | hoisted], kept}
        end
      end)

    {Enum.reverse(hoisted), Enum.reverse(kept)}
  end

  defp hoisted(
         %IR.Atom{relation: {:build, constructor}, args: [id | columns]} = head,
         body,
         state
       ) do
    names = for %IR.Var{name: name} <- columns, uniq: true, do: name

    plain? =
      is_struct(id, IR.Var) and names != [] and constructor.name != Schema.cell() and
        not limited?(constructor, state) and
        Enum.all?(columns, &(is_struct(&1, IR.Var) or constant?(&1)))

    computed =
      Enum.find(body, &match?(%IR.Compare{op: :eq, left: ^id, right: %IR.Cast{}}, &1))

    binding =
      for %IR.Atom{relation: relation, args: args} = atom when is_binary(relation) <- body,
          not settles?(state.ctx.relations[key(relation)]),
          not inside?(relation, state),
          bound = for(%IR.Var{name: name} <- args, do: name),
          names -- bound == [],
          Enum.all?(args, &(is_struct(&1, IR.Var) or is_struct(&1, IR.Wildcard) or constant?(&1))) do
        {Map.get(state.ctx.level, key(relation), 0), atom}
      end

    with true <- plain? and computed != nil and apart?(constructor, state.ctx.apart),
         [_ | _] <- binding do
      {level, atom} = Enum.min_by(binding, &elem(&1, 0))

      # Named by the constructor's columns, so that two rules that
      # build one value from one atom build it by one rule.
      renamed =
        columns
        |> Enum.zip(Schema.columns(state.ctx.schema, constructor))
        |> Enum.reduce(%{id.name => "id"}, fn
          {%IR.Var{name: name}, %{name: column}}, renamed ->
            Map.put_new(renamed, name, variable(column))

          {_constant, _column}, renamed ->
            renamed
        end)

      rename = fn
        %IR.Var{name: name} = var when is_map_key(renamed, name) ->
          %{var | name: Map.fetch!(renamed, name)}

        %IR.Var{} ->
          %IR.Wildcard{}

        other ->
          other
      end

      {:hoisted, level,
       %IR.Rule{
         heads: [%{head | args: Enum.map(head.args, rename)}],
         body: [
           %{atom | args: Enum.map(atom.args, rename)},
           %{computed | left: rename.(id), right: rename_parts(computed.right, rename)}
         ]
       }}
    else
      _not -> nil
    end
  end

  # Whether a relation's rows are final only once its recursion is
  # done: a lattice, or one with a preference. A rule that reads one
  # from outside its recursion is a level later (`levels/2`), and no
  # value is built from one's rows at its own level.
  defp settles?(%IR.Relation{prefer: by}) when by != nil, do: true

  defp settles?(%IR.Relation{fields: fields}),
    do: Enum.any?(fields, &match?({kind, _} when kind in [:min, :max], &1.type))

  defp settles?(nil), do: false

  defp apart?(_constructor, :every), do: true
  defp apart?(constructor, apart), do: MapSet.member?(apart, constructor)

  # Whether a relation is in the recursion the rule's head is in.
  defp inside?(relation, state) do
    %IR.Rule{heads: [%IR.Atom{relation: head} | _]} = state.rule
    recursion = is_binary(head) && state.ctx.recursive[key(head)]
    recursion != nil and state.ctx.recursive[key(relation)] == recursion
  end

  defp rename_parts(%IR.Var{} = var, rename), do: rename.(var)
  defp rename_parts(value, rename), do: IR.map_parts(value, &rename_parts(&1, rename))

  # A head's argument with each value it computes computed in the body.
  defp computed(%struct{} = simple, state)
       when struct in [IR.Var, IR.Int, IR.Str, IR.Bool, IR.Float, IR.Wildcard],
       do: {simple, state}

  defp computed(%IR.Cast{expr: inner} = cast, state) do
    {inner, state} = computed(inner, state)
    {%{cast | expr: inner}, state}
  end

  defp computed(%IR.Tuple{elements: elements} = tuple, state) do
    {elements, state} = Enum.map_reduce(elements, state, &computed/2)
    {%{tuple | elements: elements}, state}
  end

  defp computed(value, state) do
    {name, state} = fresh(state, "value")
    var = %IR.Var{name: name}
    {var, %{state | extra: [%IR.Compare{op: :eq, left: var, right: value} | state.extra]}}
  end

  # A rule the pass leaves out was still a rule of its head's relation,
  # and a relation is held to its limit when a rule derives it: the
  # relation keeps one, which derives nothing.
  defp held(relation, ctx) when is_binary(relation),
    do: if(is_map_key(ctx.limits, key(relation)), do: [{:held, relation}], else: [])

  defp held(_constructor, _ctx), do: []

  # For each list the rule builds of a type that bounds its length, the
  # rule that says the bound was reached: the rule's body, with the
  # list's length past its bound. No other list's bound is asked there,
  # so that a list inside one too long is still measured.
  defp past(_body, [], _at, _state), do: []

  defp past(body, bounds, at, state) do
    guards = for {length, max, _type} <- bounds, length != :always, do: guard(length, max)
    open = body -- guards

    for {length, max, type} <- bounds do
      # A list of constants past its bound is past it wherever the
      # rule's body holds.
      over =
        if length == :always,
          do: [],
          else: [%IR.Compare{op: :gt, left: %IR.Var{name: length}, right: %IR.Int{value: max}}]

      reached = %IR.Rule{
        heads: [%IR.Atom{relation: @bound, args: [%IR.Str{value: type}]}],
        body: open ++ over
      }

      {:rule, at, unnamed(unread(reached, state.taken))}
    end
  end

  defp guard(length, max),
    do: %IR.Compare{op: :le, left: %IR.Var{name: length}, right: %IR.Int{value: max}}

  # The rule without the equalities that give a value to a variable of
  # the pass's own that nothing else in the rule names: an id nothing
  # reads is not computed.
  defp unread(%IR.Rule{body: body} = rule, taken) do
    counts = Enum.frequencies(Pass.variables(rule))

    kept =
      Enum.reject(body, fn
        %IR.Compare{op: :eq, left: %IR.Var{name: name}} -> name in taken and counts[name] == 1
        _other -> false
      end)

    if kept == body, do: rule, else: unread(%{rule | body: kept}, taken)
  end

  # A field the rule named in a term and nowhere else is named once in
  # the constructor's atom, where nothing reads it: it is `_` there, as
  # a rule module would have it written. So is a variable of a positive
  # atom that only another alternative of an `or` read: each alternative
  # is a rule of its own here (`Herbrand.Pass.conjunctive/1`), and in
  # the others the variable is named once.
  defp unnamed(%IR.Rule{body: body} = rule) do
    counts = Enum.frequencies(Pass.variables(rule))

    once = fn
      %IR.Var{name: name} = var -> if counts[name] == 1, do: %IR.Wildcard{}, else: var
      other -> other
    end

    body =
      Enum.map(body, fn
        %IR.Atom{relation: {:read, _constructor}, args: [id | columns]} = atom ->
          %{atom | args: [id | Enum.map(columns, once)]}

        %IR.Atom{relation: relation, args: args} = atom when is_binary(relation) ->
          %{atom | args: Enum.map(args, once)}

        literal ->
          literal
      end)

    %{rule | body: body}
  end

  # ---------------------------------------------------------------------------
  # A variable that is a term, and terms equal to terms
  # ---------------------------------------------------------------------------

  # The rule with every variable that an equality gives a term for its
  # value replaced by the term, and every equality of two terms or two
  # tuples that hold terms taken field by field. `:never` for a rule
  # with an equality of two terms of different shapes, or an inequality
  # of one term of constants with itself.
  defp settle(%IR.Rule{heads: [head], body: body} = rule, schema) do
    case Enum.reduce_while(body, [], &split(&1, &2, schema)) do
      :never ->
        :never

      reversed ->
        body = Enum.reverse(reversed)

        case assignment(body) do
          nil ->
            %{rule | body: body}

          {at, name, term} ->
            replace = &substitute(&1, name, term)

            settle(
              %{
                rule
                | heads: [%{head | args: Enum.map(head.args, replace)}],
                  body: body |> List.delete_at(at) |> Enum.map(&substitute_literal(&1, replace))
              },
              schema
            )
        end
    end
  end

  # A value said to be of another constructor than one of its type
  # (`ways/4`), once the rule's equalities are settled: a variable an
  # equality gave a term for its value is that term by now, and a term
  # says its constructor here. The rule without the test where the
  # term is of another constructor, and `:never` where it is of that
  # one. A test of a variable is left for the id to answer.
  defp others(:never, _schema), do: :never

  defp others(%IR.Rule{body: body} = rule, schema) do
    kept =
      Enum.reduce_while(body, [], fn
        %IR.Atom{
          relation: {:other, {place, _width}},
          args: [%IR.Construct{} = term]
        },
        kept ->
          {:ok, constructor} = Schema.constructor(schema, term)

          case Schema.tag(schema, constructor) do
            {^place, _width} -> {:halt, :never}
            _another -> {:cont, kept}
          end

        literal, kept ->
          {:cont, [literal | kept]}
      end)

    if kept == :never, do: :never, else: %{rule | body: Enum.reverse(kept)}
  end

  # `_` beside a field is no comparison: it matches whatever the field
  # holds.
  defp split(%IR.Compare{op: :eq, left: %IR.Wildcard{}}, acc, _schema), do: {:cont, acc}
  defp split(%IR.Compare{op: :eq, right: %IR.Wildcard{}}, acc, _schema), do: {:cont, acc}

  defp split(%IR.Compare{op: :eq, left: left, right: right} = compare, acc, schema) do
    if structured?(left) and structured?(right) and
         (IR.holds_term?(left) or IR.holds_term?(right)) do
      case zip(left, right, schema) do
        :never ->
          {:halt, :never}

        pairs ->
          Enum.reduce_while(pairs, {:cont, acc}, fn {left, right}, {:cont, acc} ->
            case split(%IR.Compare{op: :eq, left: left, right: right}, acc, schema) do
              {:halt, :never} -> {:halt, {:halt, :never}}
              {:cont, acc} -> {:cont, {:cont, acc}}
            end
          end)
      end
    else
      {:cont, [compare | acc]}
    end
  end

  # Two terms of constants are two values or one, whatever their ids: an
  # inequality of two says nothing, and of one never holds. The rule is
  # then left out, not given a comparison of constants to fail: an
  # engine folds one away, and with it an output that no other rule
  # derives. Which it is, is asked of the values the terms spell and not
  # of their spelling (`spelled/3`); where that cannot be told here the
  # comparison is left for the ids to answer.
  defp split(%IR.Compare{op: :ne, left: left, right: right} = compare, acc, schema) do
    if IR.holds_term?(left) and Normal.ground?(uncast(left)) and Normal.ground?(uncast(right)) do
      case spelled(left, right, schema) do
        :same -> {:halt, :never}
        :apart -> {:cont, acc}
        :unknown -> {:cont, [compare | acc]}
      end
    else
      {:cont, [compare | acc]}
    end
  end

  defp split(literal, acc, _schema), do: {:cont, [literal | acc]}

  defp structured?(%struct{}), do: struct in [IR.Tuple, IR.Construct, IR.Cons, IR.Nil]

  defp zip(%IR.Tuple{elements: left}, %IR.Tuple{elements: right}, _schema)
       when length(left) == length(right),
       do: Enum.zip(left, right)

  defp zip(%IR.Construct{args: left} = one, %IR.Construct{args: right} = other, schema)
       when length(left) == length(right),
       do: if(same_constructor?(one, other, schema), do: Enum.zip(left, right), else: :never)

  defp zip(%IR.Cons{head: h1, tail: t1}, %IR.Cons{head: h2, tail: t2}, _schema),
    do: [{h1, h2}, {t1, t2}]

  defp zip(%IR.Nil{}, %IR.Nil{}, _schema), do: []
  defp zip(_left, _right, _schema), do: :never

  # Whether two terms name one constructor: the constructor each names
  # as its union declares it, since a name is matched without regard to
  # case and one term may say its union where the other need not.
  defp same_constructor?(%IR.Construct{} = one, %IR.Construct{} = other, schema) do
    case {Schema.constructor(schema, one), Schema.constructor(schema, other)} do
      {{:ok, found}, {:ok, also}} ->
        {key(found.type), key(found.name)} == {key(also.type), key(also.name)}

      # A term that names no constructor is the checker's to refuse.
      _unresolved ->
        key(one.constructor) == key(other.constructor)
    end
  end

  # Whether two values of constants are one value (`:same`) or two
  # (`:apart`), by what they spell: a cast is the value under it, a
  # constructor is the one its union declares, and a float is its
  # number. `:unknown` where the spelling does not say: two floats that
  # differ as an `f64` and are one as an `f32`, of a width nothing here
  # knows, and any value that is no constant.
  defp spelled(%IR.Cast{expr: inner}, other, schema), do: spelled(inner, other, schema)
  defp spelled(one, %IR.Cast{expr: inner}, schema), do: spelled(one, inner, schema)

  defp spelled(%struct{value: one}, %struct{value: other}, _schema)
       when struct in [IR.Int, IR.Str, IR.Bool],
       do: if(one == other, do: :same, else: :apart)

  defp spelled(%IR.Float{text: one}, %IR.Float{text: other}, _schema) do
    held = fn text, type ->
      case Herbrand.Reference.Value.float_of_decimal(text, type) do
        {:ok, value} -> value
        :error -> {:unread, text}
      end
    end

    cond do
      held.(one, :f64) === held.(other, :f64) -> :same
      held.(one, :f32) === held.(other, :f32) -> :unknown
      true -> :apart
    end
  end

  defp spelled(%IR.Construct{args: left} = one, %IR.Construct{args: right} = other, schema) do
    if length(left) == length(right) and same_constructor?(one, other, schema),
      do: all_spelled(Enum.zip(left, right), schema),
      else: :apart
  end

  defp spelled(%IR.Tuple{elements: left}, %IR.Tuple{elements: right}, schema)
       when length(left) == length(right),
       do: all_spelled(Enum.zip(left, right), schema)

  defp spelled(%IR.Cons{head: h1, tail: t1}, %IR.Cons{head: h2, tail: t2}, schema),
    do: all_spelled([{h1, h2}, {t1, t2}], schema)

  defp spelled(%IR.Nil{}, %IR.Nil{}, _schema), do: :same
  defp spelled(%IR.Nil{}, %IR.Cons{}, _schema), do: :apart
  defp spelled(%IR.Cons{}, %IR.Nil{}, _schema), do: :apart
  defp spelled(_one, _other, _schema), do: :unknown

  # A value with its casts taken off, at any depth: a cast says a type
  # and changes no value.
  defp uncast(%IR.Cast{expr: inner}), do: uncast(inner)
  defp uncast(value), do: IR.map_parts(value, &uncast/1)

  # Values of several parts are one where every part is, and two where
  # any part is.
  defp all_spelled(pairs, schema) do
    verdicts = Enum.map(pairs, fn {one, other} -> spelled(one, other, schema) end)

    cond do
      :apart in verdicts -> :apart
      :unknown in verdicts -> :unknown
      true -> :same
    end
  end

  # The first equality that gives a variable nothing else binds a value
  # that holds a term: its place, the variable and the value.
  defp assignment(body) do
    bound = bound(body)

    body
    |> Enum.with_index()
    |> Enum.find_value(fn
      {%IR.Compare{op: :eq, left: left, right: right}, at} ->
        assigned(left, right, at, bound) || assigned(right, left, at, bound)

      _other ->
        nil
    end)
  end

  defp assigned(%IR.Var{name: name}, value, at, bound) do
    if IR.holds_term?(value) and Map.get(bound, name) == {:assigned, at}, do: {at, name, value}
  end

  defp assigned(_side, _value, _at, _bound), do: nil

  # How each variable of a body comes by its value: from a positive
  # atom or a match (`:bound`), or from the equality at an index that
  # gives it a value computed from what is bound (`{:assigned, at}`).
  defp bound(body) do
    # A test of a value's constructor (`others/2`) binds nothing.
    init =
      for %IR.Atom{relation: relation, args: args} when is_binary(relation) <- body,
          arg <- args,
          name <- Normal.pattern_vars(arg),
          into: %{},
          do: {name, :bound}

    equalities =
      for {%IR.Compare{op: :eq, left: left, right: right}, at} <- Enum.with_index(body),
          do: {at, left, right}

    settle_bound(equalities, init, %{})
  end

  defp settle_bound(equalities, bound, done) do
    {next, done_next} =
      Enum.reduce(equalities, {bound, done}, fn {at, left, right}, {bound, done} ->
        cond do
          is_map_key(done, at) ->
            {bound, done}

          name = gives(left, right, bound) || gives(right, left, bound) ->
            {Map.put(bound, name, {:assigned, at}), Map.put(done, at, true)}

          closed?(left, bound) and opens?(right, bound) and structured?(right) ->
            {put_bound(bound, right), Map.put(done, at, true)}

          closed?(right, bound) and opens?(left, bound) and structured?(left) ->
            {put_bound(bound, left), Map.put(done, at, true)}

          true ->
            {bound, done}
        end
      end)

    if map_size(done_next) == map_size(done),
      do: next,
      else: settle_bound(equalities, next, done_next)
  end

  defp gives(%IR.Var{name: name}, value, bound) when not is_map_key(bound, name) do
    if name not in vars(value) and closed?(value, bound), do: name
  end

  defp gives(_side, _value, _bound), do: nil

  defp put_bound(bound, pattern),
    do: Enum.reduce(Normal.pattern_vars(pattern), bound, &Map.put_new(&2, &1, :bound))

  defp closed?(value, bound),
    do: not wild?(value) and Enum.all?(vars(value), &is_map_key(bound, &1))

  defp opens?(value, bound) do
    open = Normal.pattern_vars(value)

    (wild?(value) or Enum.any?(open, &(not is_map_key(bound, &1)))) and
      Enum.all?(vars(value) -- open, &is_map_key(bound, &1))
  end

  defp wild?(%IR.Wildcard{}), do: true
  defp wild?(value), do: value |> IR.parts() |> Enum.any?(&wild?/1)

  # The variables of a value, an aggregate's own apart.
  defp vars(%IR.Var{name: name}), do: [name]
  defp vars(%IR.Aggregate{}), do: []
  defp vars(value), do: value |> IR.parts() |> Enum.flat_map(&vars/1)

  defp substitute(%IR.Var{name: name}, name, term), do: term

  defp substitute(%IR.Aggregate{target: target, body: body} = aggregate, name, term) do
    replace = &substitute(&1, name, term)

    %{
      aggregate
      | target: target && replace.(target),
        body: Enum.map(body, &substitute_literal(&1, replace))
    }
  end

  defp substitute(value, name, term), do: IR.map_parts(value, &substitute(&1, name, term))

  defp substitute_literal(%IR.Atom{args: args} = atom, replace),
    do: %{atom | args: Enum.map(args, replace)}

  defp substitute_literal(%IR.Not{literal: literal} = negation, replace),
    do: %{negation | literal: substitute_literal(literal, replace)}

  defp substitute_literal(%{left: left, right: right} = literal, replace),
    do: %{literal | left: replace.(left), right: replace.(right)}

  # ---------------------------------------------------------------------------
  # Types of variables
  # ---------------------------------------------------------------------------

  # The type of each variable a positive atom binds, as its column is
  # declared. A term's variables are typed as the term is taken apart.
  defp types(body, state) do
    types =
      for %IR.Atom{relation: relation, args: args} when is_binary(relation) <- body,
          %IR.Relation{fields: fields} <- [state.ctx.relations[key(relation)]],
          {%IR.Var{name: name}, field} <- Enum.zip(args, fields),
          reduce: state.types do
        types -> Map.put_new(types, name, plain(field.type))
      end

    %{state | types: types}
  end

  # A variable's type from an equality with a variable or a cast whose
  # type is known, and a tuple's variables' from the record it is held
  # equal to.
  defp carry(body, state) do
    schema = state.ctx.schema

    types =
      Enum.reduce(body, state.types, fn
        %IR.Compare{op: :eq, left: left, right: right}, types ->
          types
          |> carry(left, type_of(right, types), schema)
          |> carry(right, type_of(left, types), schema)

        _other, types ->
          types
      end)

    if types == state.types, do: state, else: carry(body, %{state | types: types})
  end

  defp carry(types, _side, nil, _schema), do: types
  defp carry(types, %IR.Var{name: name}, type, _schema), do: Map.put_new(types, name, type)

  defp carry(types, %IR.Tuple{elements: elements}, type, schema) do
    case Schema.kind(schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        elements
        |> Enum.zip(fields)
        |> Enum.reduce(types, fn {element, {_field, type}}, types ->
          carry(types, element, type, schema)
        end)

      _other ->
        types
    end
  end

  defp carry(types, _side, _type, _schema), do: types

  defp type_of(%IR.Var{name: name}, types), do: Map.get(types, name)
  defp type_of(%IR.Cast{type: type}, _types), do: type
  defp type_of(_other, _types), do: nil

  # ---------------------------------------------------------------------------
  # Terms taken apart
  # ---------------------------------------------------------------------------

  # The body's positive atoms and its equalities with a term, lowered:
  # by each literal's index, what takes its place. An equality waits
  # until the type of its value is known, which another's term may say.
  defp matches(body, state) do
    {done, waiting, state} =
      body
      |> Enum.with_index()
      |> Enum.reduce({%{}, [], state}, fn
        # A test of a variable's id (`others/2`) reads no relation.
        {%IR.Atom{relation: {:other, _tag}}, _at}, acc ->
          acc

        {%IR.Atom{relation: relation, args: args} = atom, at}, {done, waiting, state} ->
          %IR.Relation{fields: fields} = Map.fetch!(state.ctx.relations, key(relation))

          {args, {more, state}} =
            args
            |> Enum.zip(fields)
            |> Enum.map_reduce({[], state}, fn {arg, field}, {more, state} ->
              type = plain(field.type)

              cond do
                not IR.term?(arg) ->
                  {arg, {more, state}}

                ground?(arg) ->
                  {id, state} = value(arg, type, :compare, state)
                  {id, {more, state}}

                true ->
                  {name, state} = fresh(state, stem(arg))
                  state = %{state | types: Map.put(state.types, name, type)}
                  {%IR.Var{name: name}, {[{at, %IR.Var{name: name}, arg} | more], state}}
              end
            end)

          {Map.put(done, at, [%{atom | args: args}]), Enum.reverse(more) ++ waiting, state}

        {%IR.Compare{op: :eq, left: left, right: right} = compare, at}, {done, waiting, state} ->
          cond do
            not (IR.holds_term?(left) or IR.holds_term?(right)) ->
              {done, waiting, state}

            structured?(right) ->
              {subject, state} = subject(left, state)
              {Map.put(done, at, subject.before), [{at, subject.var, right} | waiting], state}

            structured?(left) ->
              {subject, state} = subject(right, state)
              {Map.put(done, at, subject.before), [{at, subject.var, left} | waiting], state}

            true ->
              raise Herbrand.Pass.Error, "the pass cannot lower #{inspect(compare)}"
          end

        _other, acc ->
          acc
      end)

    take(Enum.reverse(waiting), done, carry(body, state), body)
  end

  # The value a term is held equal to, as a variable: itself, or a new
  # one bound to it.
  defp subject(%IR.Var{} = var, state), do: {%{var: var, before: []}, state}

  defp subject(value, state) do
    {name, state} = fresh(state, "value")
    var = %IR.Var{name: name}
    state = if type = type_of(value, state.types), do: put_type(state, name, type), else: state
    {%{var: var, before: [%IR.Compare{op: :eq, left: var, right: value}]}, state}
  end

  defp put_type(state, name, type), do: %{state | types: Map.put_new(state.types, name, type)}

  defp take([], done, state, _body), do: {done, state}

  defp take(waiting, done, state, body) do
    {left, done, state, progress?} =
      Enum.reduce(waiting, {[], done, state, false}, fn {at, var, pattern} = item,
                                                        {left, done, state, progress?} ->
        type = Map.get(state.types, var.name) || own_type(pattern, state)

        if type == nil do
          {[item | left], done, state, progress?}
        else
          {literals, more, state} = apart(var, pattern, type, at, state)
          done = Map.update(done, at, literals, &(&1 ++ literals))
          {Enum.reverse(more) ++ left, done, state, true}
        end
      end)

    cond do
      left == [] ->
        {done, state}

      progress? ->
        take(Enum.reverse(left), done, carry(body, state), body)

      true ->
        raise Herbrand.Pass.Error,
              "nothing says which list type a list is of: the program does not check " <>
                "(`Herbrand.Check`, H102)"
    end
  end

  defp own_type(%IR.Construct{} = term, state) do
    case Schema.constructor(state.ctx.schema, term) do
      {:ok, %{type: type}} -> {:named, type}
      :error -> nil
    end
  end

  defp own_type(_pattern, _state), do: nil

  # A variable held equal to a term or to a tuple that holds terms: the
  # literals that say so, and the equalities left for the tuple's terms.
  defp apart(var, %IR.Tuple{elements: elements}, type, at, state) do
    fields =
      case Schema.kind(state.ctx.schema, type) do
        {:tuple, fields} when length(fields) == length(elements) -> fields
        _other -> raise Herbrand.Pass.Error, "a tuple is matched with a value of #{inspect(type)}"
      end

    {elements, {more, state}} =
      elements
      |> Enum.zip(fields)
      |> Enum.map_reduce({[], state}, fn {element, {_field, type}}, {more, state} ->
        cond do
          IR.holds_term?(element) ->
            {name, state} = fresh(state, stem(element))
            state = put_type(state, name, type)
            {%IR.Var{name: name}, {[{at, %IR.Var{name: name}, element} | more], state}}

          is_struct(element, IR.Var) ->
            {element, {more, put_type(state, element.name, type)}}

          true ->
            {element, {more, state}}
        end
      end)

    literal = %IR.Compare{op: :eq, left: var, right: %IR.Tuple{elements: elements}}
    {[literal], Enum.reverse(more), state}
  end

  defp apart(var, term, type, _at, state) do
    {literals, state} = pattern(term, var, type, state)
    {literals, [], state}
  end

  # A term taken apart: the literals that hold `var` (a variable of the
  # term's type) to it.
  defp pattern(%IR.Nil{}, var, _type, state),
    do: {[%IR.Compare{op: :eq, left: var, right: %IR.Int{value: 0}}], state}

  defp pattern(term, var, type, state) do
    case state.memo do
      %{^term => ^var} ->
        {[], state}

      %{^term => id} ->
        {[%IR.Compare{op: :eq, left: var, right: id}], state}

      _new ->
        constructor = constructor!(term, type, state)
        state = if wild?(term), do: state, else: %{state | memo: Map.put(state.memo, term, var)}
        {columns, state} = columns(term, constructor, :pattern, state)
        after_atom = state.pending
        state = %{state | pending: []}

        # A union's term that reads no field asks only which constructor
        # the value is of, and the id says: no relation is read. Of a
        # type's only constructor it asks nothing.
        match =
          case {Enum.all?(columns, &is_struct(&1, IR.Wildcard)), term} do
            {true, %IR.Construct{}} ->
              case Schema.tag(state.ctx.schema, constructor) do
                nil -> []
                tag -> [tagged(var, tag, :eq)]
              end

            _reads ->
              [%IR.Atom{relation: {:read, constructor}, args: [var | columns]}]
          end

        {match ++ Enum.reverse(after_atom), state}
    end
  end

  # ---------------------------------------------------------------------------
  # Negated atoms, aggregates and comparisons
  # ---------------------------------------------------------------------------

  # A body literal as it stands once the body's terms are taken apart.
  defp tested({literal, at}, first, state) do
    case {first, literal} do
      {%{^at => literals}, _literal} ->
        {literals, state}

      {_first, %IR.Atom{relation: {:other, tag}, args: [value]}} ->
        {[tagged(value, tag, :ne)], state}

      {_first, %IR.Not{literal: %IR.Atom{} = atom} = negation} ->
        {atom, state} = tests(atom, state)
        {[%{negation | literal: atom}], state}

      {_first, %IR.Compare{op: op, left: left, right: right} = compare} ->
        {left, state} = counted(left, state)
        {right, state} = counted(right, state)

        if op in [:eq, :ne] and (IR.holds_term?(left) or IR.holds_term?(right)),
          do: compared(compare, left, right, state),
          else: {[%{compare | left: left, right: right}], state}

      {_first, %IR.StringConstraint{left: left, right: right} = constraint} ->
        {left, state} = counted(left, state)
        {right, state} = counted(right, state)
        {[%{constraint | left: left, right: right}], state}

      {_first, other} ->
        {[other], state}
    end
  end

  # A comparison with a term on a side, both sides as ids.
  defp compared(compare, left, right, state) do
    type =
      type_of(left, state.types) || type_of(right, state.types) || own_type(left, state) ||
        own_type(right, state)

    if type == nil do
      raise Herbrand.Pass.Error,
            "nothing says which list type a list is of: the program does not check " <>
              "(`Herbrand.Check`, H102)"
    end

    before = length(state.compared)
    mutual? = IR.holds_term?(left) and IR.holds_term?(right)

    {left, state} = value(left, type, :compare, state)
    {right, state} = value(right, type, :compare, state)
    compare = %{compare | left: left, right: right}

    # Two terms compared with each other are held apart from each
    # other: neither need be a value any row holds.
    mutual =
      if mutual? do
        new = Enum.take(state.compared, length(state.compared) - before)
        for {constructor, _id, _columns} <- new, do: constructor
      else
        []
      end

    {[compare], %{state | mutual: mutual ++ state.mutual, apart: [compare | state.apart]}}
  end

  # The aggregates of a value, each with the atoms of its body lowered.
  defp counted(%IR.Aggregate{body: body} = aggregate, state) do
    {body, state} =
      Enum.map_reduce(body, state, fn
        %IR.Atom{} = atom, state ->
          tests(atom, state)

        %IR.Not{literal: %IR.Atom{} = atom} = negation, state ->
          {atom, state} = tests(atom, state)
          {%{negation | literal: atom}, state}

        other, state ->
          {other, state}
      end)

    {%{aggregate | body: body}, state}
  end

  defp counted(%struct{} = value, state)
       when struct in [IR.BinOp, IR.Call, IR.Tuple, IR.Cast, IR.Construct, IR.Cons] do
    {parts, state} = Enum.map_reduce(IR.parts(value), state, &counted/2)
    {put_parts(value, parts), state}
  end

  defp counted(value, state), do: {value, state}

  defp put_parts(%IR.BinOp{} = op, [left, right]), do: %{op | left: left, right: right}
  defp put_parts(%IR.Call{} = call, args), do: %{call | args: args}
  defp put_parts(%IR.Tuple{} = tuple, elements), do: %{tuple | elements: elements}
  defp put_parts(%IR.Cast{} = cast, [inner]), do: %{cast | expr: inner}
  defp put_parts(%IR.Construct{} = term, args), do: %{term | args: args}
  defp put_parts(%IR.Cons{} = cell, [head, tail]), do: %{cell | head: head, tail: tail}

  # An atom that tests: negated, or in an aggregate. Its terms of
  # constants are ids, and a term the body takes apart is that id. With
  # any other term the atom is read through a relation of its own.
  defp tests(%IR.Atom{relation: relation, args: args} = atom, state) do
    %IR.Relation{fields: fields} = Map.fetch!(state.ctx.relations, key(relation))

    {simple, state} =
      args
      |> Enum.zip(fields)
      |> Enum.map_reduce(state, fn {arg, field}, state ->
        cond do
          not IR.term?(arg) -> {arg, state}
          is_map_key(state.memo, arg) -> {Map.fetch!(state.memo, arg), state}
          ground?(arg) -> value(arg, plain(field.type), :compare, state)
          true -> {arg, state}
        end
      end)

    if Enum.any?(simple, &IR.term?/1) do
      {simple, state} =
        simple
        |> Enum.zip(fields)
        |> Enum.map_reduce(state, fn {arg, field}, state ->
          atomized(arg, plain(field.type), state)
        end)

      where(%{atom | args: simple}, fields, state)
    else
      {%{atom | args: simple}, state}
    end
  end

  # A term with each computed field given a variable of its own, bound
  # in the rule: the relation made for the atom holds that variable.
  defp atomized(%struct{} = term, type, state) when struct in [IR.Construct, IR.Cons] do
    constructor = constructor!(term, type, state)

    {parts, state} =
      term
      |> IR.parts()
      |> Enum.zip(constructor.fields)
      |> Enum.map_reduce(state, fn {part, {_field, type}}, state ->
        atomized(part, type, state)
      end)

    {put_parts(term, parts), state}
  end

  defp atomized(%IR.Tuple{elements: elements} = tuple, type, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        {elements, state} =
          elements
          |> Enum.zip(fields)
          |> Enum.map_reduce(state, fn {element, {_field, type}}, state ->
            atomized(element, type, state)
          end)

        {%{tuple | elements: elements}, state}

      _other ->
        {tuple, state}
    end
  end

  defp atomized(%struct{} = simple, _type, state)
       when struct in [IR.Var, IR.Wildcard, IR.Int, IR.Str, IR.Bool, IR.Nil],
       do: {simple, state}

  defp atomized(computed, type, state) do
    {name, state} = fresh(state, "field")
    var = %IR.Var{name: name}
    bind = %IR.Compare{op: :eq, left: var, right: computed}
    {var, put_type(%{state | extra: [bind | state.extra]}, name, type)}
  end

  # The relation made for an atom that tests terms: the atom's
  # variables, for the rows of its relation that match.
  defp where(%IR.Atom{relation: relation, args: args} = atom, fields, state) do
    typed =
      args
      |> Enum.zip(fields)
      |> Enum.flat_map(fn {arg, field} -> typed(arg, plain(field.type), state) end)
      |> Enum.uniq_by(&elem(&1, 0))

    name = "herbrand__where#{state.helpers}"

    {columns, row} =
      case typed do
        [] ->
          {[%IR.Field{name: "any", type: :symbol}], [%IR.Str{value: "any"}]}

        typed ->
          {for(
             {{_var, type}, at} <- Enum.with_index(typed),
             do: %IR.Field{name: "a#{at}", type: type}
           ), for({var, _type} <- typed, do: %IR.Var{name: var})}
      end

    declared = %IR.Relation{name: name, fields: columns}
    made = %IR.Rule{heads: [%IR.Atom{relation: name, args: row}], body: [atom]}
    ctx = %{state.ctx | relations: Map.put(state.ctx.relations, key(name), declared)}
    at = Map.get(ctx.level, key(relation), 0)
    {rules, helpers} = conjunction(made, at, state.helpers + 1, ctx)

    state = %{
      state
      | helpers: helpers,
        made: Enum.reverse(rules) ++ [{:keep, declared} | state.made],
        ctx: ctx
    }

    {%IR.Atom{relation: name, args: row}, state}
  end

  # Each variable of an atom's argument with the type of its place.
  defp typed(%IR.Var{name: name}, type, _state), do: [{name, type}]

  defp typed(%IR.Tuple{elements: elements}, type, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        elements
        |> Enum.zip(fields)
        |> Enum.flat_map(fn {element, {_field, type}} -> typed(element, type, state) end)

      _other ->
        []
    end
  end

  defp typed(%struct{} = term, type, state) when struct in [IR.Construct, IR.Cons] do
    constructor = constructor!(term, type, state)

    term
    |> IR.parts()
    |> Enum.zip(constructor.fields)
    |> Enum.flat_map(fn {part, {_field, type}} -> typed(part, type, state) end)
  end

  defp typed(other, _type, state) do
    for name <- vars(other) do
      case state.types do
        %{^name => type} ->
          {name, type}

        _unknown ->
          raise Herbrand.Pass.Error,
                "the pass cannot tell the type of `#{name}` in a negated or counted atom"
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Values: built, compared, laid in columns
  # ---------------------------------------------------------------------------

  # A value of `type` as the lowered rule spells it. A term the rule has
  # an id for is that id. Any other is built (`:build`, in a head: its
  # rows are derived too) or only hashed (`:compare`).
  defp value(%IR.Nil{}, _type, _how, state), do: {%IR.Int{value: 0}, state}

  defp value(%struct{} = term, type, how, state) when struct in [IR.Construct, IR.Cons] do
    # A term of constants that is only compared is its id, a constant,
    # whatever variable the body holds the same value in: an atom takes
    # the constant, and no expression.
    known = if how == :compare and ground?(term), do: %{}, else: state.memo

    case known do
      %{^term => id} ->
        {id, state}

      _new ->
        constructor = constructor!(term, type, state)
        {columns, state} = columns(term, constructor, how, state)
        {before, state} = Map.get_and_update!(state, :pending, &{&1, []})
        state = %{state | extra: before ++ state.extra}

        {id, state} =
          if Enum.all?(columns, &constant?/1),
            do: constant_id(constructor, columns, how, state),
            else: computed_id(term, constructor, columns, how, state)

        if how == :build,
          do: built(term, id, constructor, columns, state),
          else: {id, held_apart(constructor, id, columns, state)}
    end
  end

  defp value(%IR.Tuple{elements: elements} = tuple, type, how, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        {elements, state} =
          elements
          |> Enum.zip(fields)
          |> Enum.map_reduce(state, fn {element, {_field, type}}, state ->
            {lowered, state} = value(element, type, how, state)
            {typed_id(lowered, element, type), state}
          end)

        {%{tuple | elements: elements}, state}

      _other ->
        {tuple, state}
    end
  end

  # A cast around a term says which type the term is of (the way to say
  # it of a list, which names none), and the value is the term's id.
  defp value(%IR.Cast{expr: %struct{} = term, type: cast}, _type, how, state)
       when struct in [IR.Construct, IR.Cons, IR.Nil],
       do: value(term, cast, how, state)

  defp value(other, _type, _how, state), do: {other, state}

  # The id of a term whose columns are all constants, computed here.
  defp constant_id(constructor, columns, how, state) do
    prefix = Values.prefix(constructor, state.ctx.salt)
    max = Schema.max(state.ctx.schema, constructor.type)
    hashed = Values.hash(prefix ++ Enum.map(columns, & &1.value))
    length = max && Values.length_of(List.last(columns).value) + 1

    id = %IR.Int{
      value: Values.identify(hashed, state.ctx.bits, length || tag(constructor, state))
    }

    # A list of constants past its bound: a fact states it in every
    # solve, and a rule builds it where its body holds.
    cond do
      not (how == :build and max != nil and length > max) ->
        {id, state}

      state.fact? ->
        {id, %{state | facts: [{:reached, constructor.type} | state.facts], over?: true}}

      true ->
        bounds = [{:always, max, constructor.type} | state.bounds]
        {id, %{state | bounds: bounds, strict?: true, over?: true}}
    end
  end

  # The id of a term with a column the rule binds: its hash, as an
  # expression, or (built) the variable an equality gives it.
  defp computed_id(term, constructor, columns, how, state) do
    prefix = Values.prefix(constructor, state.ctx.salt)
    max = Schema.max(state.ctx.schema, constructor.type)

    # A hash's argument says its type, as a column's variable does: a
    # bare number there is read as a `number`, and a count would take
    # the hash's own width.
    typed =
      for {column, %{type: type}} <-
            Enum.zip(columns, Schema.columns(state.ctx.schema, constructor)) do
        case Schema.kind(state.ctx.schema, type) do
          {:scalar, primitive} when primitive in [:symbol, :bool] -> column
          {:scalar, :int32} when is_struct(column, IR.Int) -> column
          _number_or_id -> %IR.Cast{expr: column, type: type}
        end
      end

    length = max && measured(List.last(columns), state)

    # A list of a bounded type says its length in its id, and a value of
    # a union of several constructors its constructor.
    hash = fn length ->
      hash(prefix, typed, constructor.type, state.ctx.bits, length || tag(constructor, state))
    end

    cond do
      how != :build ->
        {hash.(length), state}

      max == nil ->
        bind(term, hash.(nil), state)

      # The list's length is known here: its tail is a list of
      # constants, or one this rule builds. Within the bound it is
      # built with no test, and past it the rule builds nothing and
      # says so wherever its body holds.
      is_struct(length, IR.Int) ->
        {var, state} = bind(term, hash.(%IR.Int{value: min(length.value, 255)}), state)
        state = %{state | lengths: Map.put(state.lengths, var.name, length.value), strict?: true}

        if length.value > max do
          bounds = [{:always, max, constructor.type} | state.bounds]
          {var, %{state | bounds: bounds, over?: true}}
        else
          {var, state}
        end

      # A list of a bounded type is built where its length is within
      # the bound, and the length is in its id.
      true ->
        {measure, state} = fresh(state, "length")
        held = %IR.Var{name: measure}

        measured = [
          guard(measure, max),
          %IR.Compare{op: :eq, left: held, right: length}
        ]

        {var, state} = bind(term, hash.(held), %{state | extra: measured ++ state.extra})
        bounds = [{measure, max, constructor.type} | state.bounds]
        {var, %{state | bounds: bounds, strict?: true}}
    end
  end

  # A new variable of the rule, given a term's id by an equality.
  defp bind(term, id, state) do
    {name, state} = fresh(state, stem(term))
    var = %IR.Var{name: name}
    {var, %{state | extra: [%IR.Compare{op: :eq, left: var, right: id} | state.extra]}}
  end

  # A term built in a head: its id, and the row of its constructor's
  # relation.
  defp built(term, id, constructor, columns, state) do
    cond do
      # A list past its bound is no value, and has no row.
      state.over? ->
        {id, state}

      # A term of constants is the same value whatever the rule binds:
      # its row is a fact, and no head of the rule. A type that limits
      # its values counts the ones a solve builds, so a rule's term of
      # constants of such a type is built with the rule's row, as any
      # other term is.
      is_struct(id, IR.Int) and (state.fact? or not limited?(constructor, state)) ->
        fact = {:built, constructor, [id | columns]}
        {id, %{state | facts: [fact | state.facts], memo: Map.put(state.memo, term, id)}}

      true ->
        head = %IR.Atom{relation: {:build, constructor}, args: [id | columns]}

        state = %{
          state
          | memo: Map.put(state.memo, term, id),
            strict?: state.strict? or limited?(constructor, state)
        }

        if is_struct(id, IR.Var) and counted_inside?(constructor, state),
          do: {id, %{state | joined: [head | state.joined]}},
          else: {id, %{state | heads: [head | state.heads]}}
    end
  end

  # ---------------------------------------------------------------------------
  # Terms that are only compared
  # ---------------------------------------------------------------------------

  # A term that a rule writes and only compares (a term of constants as
  # an atom's argument, positive, negated or counted, or inside a
  # pattern; any term on a side of `!=`) is a value the solve holds,
  # though no row holds it: its id is compared with the ids of values
  # that rows do hold, and under another value's id it would be read as
  # that value. So it is held apart as a built value is, without being
  # built: its id and columns are a row of `type__constructor__compared`,
  # which no rule of the program reads, no limit counts and no output
  # writes, and the collision rules hold that row against the
  # constructor's own (`compared_collisions/3`). A term of constants is
  # a fact of that relation. A computed one is a row for each binding of
  # the rule's body, the comparisons of such terms left out: a
  # comparison that two values under one id decide wrongly must not keep
  # back the row that says so. Two terms compared with each other
  # (`{:at, s} != {:at, t}`) are held apart from each other too.
  #
  # A constructor with no field has one value, and nothing to hold it
  # apart from.
  defp held_apart(_constructor, _id, [], state), do: state

  defp held_apart(constructor, id, columns, state),
    do: %{state | compared: [{constructor, id, columns} | state.compared]}

  # What holds a rule's compared terms: a fact for each term of
  # constants, and for each computed one a rule of the rule's body.
  defp compared(body, at, state) do
    open = body -- state.apart

    {made, _state} =
      state.compared
      |> Enum.reverse()
      |> Enum.uniq()
      |> Enum.map_reduce(state, fn
        {constructor, %IR.Int{} = id, columns}, state ->
          {{:compared, constructor, [id | columns]}, state}

        {constructor, id, columns}, state ->
          {name, state} = fresh(state, "compared")
          var = %IR.Var{name: name}

          {columns, {binds, state}} =
            Enum.map_reduce(columns, {[], state}, fn column, {binds, state} ->
              if is_struct(column, IR.Var) or constant?(column) do
                {column, {binds, state}}
              else
                {name, state} = fresh(state, "field")
                field = %IR.Var{name: name}
                {field, {[%IR.Compare{op: :eq, left: field, right: column} | binds], state}}
              end
            end)

          # A compared term may hold a value of a field's parent type:
          # the comparison is a join, which a subtype's column takes.
          # Its row is a head, which does not, so the value is read as
          # the field's type there.
          columns =
            Enum.zip_with(
              columns,
              Schema.columns(state.ctx.schema, constructor),
              fn column, %{type: type} ->
                if not constant?(column) and Schema.subtype?(state.ctx.schema, type),
                  do: %IR.Cast{expr: column, type: type},
                  else: column
              end
            )

          rule = %IR.Rule{
            heads: [%IR.Atom{relation: {:compare, constructor}, args: [var | columns]}],
            body: open ++ Enum.reverse(binds) ++ [%IR.Compare{op: :eq, left: var, right: id}]
          }

          {{:rule, at, unnamed(unread(rule, state.taken))}, state}
      end)

    made ++ for(constructor <- Enum.uniq(state.mutual), do: {:mutual, constructor})
  end

  # Whether a value the rule builds is counted where it is built: its
  # type limits its values, and the rule reads the recursion its head is
  # in, which may build them without end.
  defp counted_inside?(constructor, state) do
    %IR.Rule{heads: [%IR.Atom{relation: relation} | _], body: body} = state.rule

    recursion = is_binary(relation) && state.ctx.recursive[key(relation)]

    limited?(constructor, state) and recursion != nil and
      Enum.any?(IR.body_references(body), fn {_how, read} ->
        is_binary(read) and state.ctx.recursive[key(read)] == recursion
      end)
  end

  defp limited?(constructor, state),
    do: Schema.limit(state.ctx.schema, constructor.type) != nil

  # The length of a list from its tail's column: one more than a
  # constant's, than that of a list the rule has just built, or than the
  # low byte of the tail's id.
  defp measured(%IR.Int{value: tail}, _state), do: %IR.Int{value: Values.length_of(tail) + 1}

  defp measured(%IR.Var{name: name}, %{lengths: lengths}) when is_map_key(lengths, name),
    do: %IR.Int{value: Map.fetch!(lengths, name) + 1}

  defp measured(tail, _state) do
    %IR.BinOp{
      op: :add,
      left: %IR.BinOp{
        op: :band,
        left: %IR.Cast{expr: tail, type: :uint64},
        right: %IR.Int{value: 255}
      },
      right: %IR.Int{value: 1}
    }
  end

  # An id written as a number inside a tuple says its type: a tuple of
  # numbers alone is read as one of plain numbers.
  defp typed_id(%IR.Int{} = id, element, type) do
    if IR.term?(element), do: %IR.Cast{expr: id, type: type}, else: id
  end

  defp typed_id(lowered, _element, _type), do: lowered

  defp constant?(%struct{}), do: struct in [IR.Int, IR.Str, IR.Bool]

  # What a constructor's ids say of it in their low bits
  # (`Herbrand.Values.identify/3`), or `nil` for its type's only one.
  defp tag(constructor, state) do
    case Schema.tag(state.ctx.schema, constructor) do
      nil -> nil
      {place, width} -> {:tag, place, width}
    end
  end

  # The id of a value as an expression: the hash of its contents, held
  # to `bits` bits; for a list of a bounded type its length in the low
  # byte, and for a value of a union of several constructors its
  # constructor's place in the low bits (`Herbrand.Values.identify/3`).
  defp hash(prefix, columns, type, bits, mark) do
    words =
      Enum.map(prefix, fn
        word when is_binary(word) -> %IR.Str{value: word}
        word when is_integer(word) -> %IR.Int{value: word}
      end)

    call = %IR.Call{name: "hash", args: words ++ columns}
    band = &%IR.BinOp{op: :band, left: call, right: %IR.Int{value: &1}}
    bor = &%IR.BinOp{op: :bor, left: &1, right: &2}

    sized =
      case mark do
        nil when bits == 64 ->
          call

        nil ->
          band.(Bitwise.bsl(1, bits) - 1)

        {:tag, place, width} ->
          bor.(band.(Values.tag_mask(bits, width)), %IR.Int{value: place})

        length ->
          bor.(band.(Bitwise.band(Bitwise.bsl(1, bits) - 1, Values.length_mask())), length)
      end

    %IR.Cast{expr: sized, type: {:named, type}}
  end

  # Whether a value held in `value` is of the constructor, or of another
  # of its type (`op` is `:eq` or `:ne`): read from the id's low bits,
  # with no relation.
  defp tagged(value, {place, width}, op) do
    %IR.Compare{
      op: op,
      left: %IR.BinOp{
        op: :band,
        left: %IR.Cast{expr: value, type: :uint64},
        right: %IR.Int{value: Bitwise.bsl(1, width) - 1}
      },
      right: %IR.Int{value: place}
    }
  end

  defp constructor!(%IR.Construct{constructor: name, args: args} = term, _type, state) do
    case Schema.constructor(state.ctx.schema, term) do
      {:ok, %{fields: fields} = constructor} when length(fields) == length(args) ->
        constructor

      _other ->
        raise Herbrand.Pass.Error,
              "`:#{name}` is no constructor of #{length(args)} fields: the program does not " <>
                "check (`Herbrand.Check`, H101)"
    end
  end

  defp constructor!(%IR.Cons{}, type, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:list, name, _element} ->
        [cell] = Schema.constructors(state.ctx.schema, name)
        cell

      _other ->
        raise Herbrand.Pass.Error,
              "a list stands where #{inspect(type)} is held: the program does not check " <>
                "(`Herbrand.Check`, H102)"
    end
  end

  # A term's fields as the columns of its constructor's relation: each
  # a variable, a constant or `_`. A field that is a record is laid
  # flat. What must be said beside the columns (a record variable's
  # components, a computed field's value) is left in `pending`.
  defp columns(term, constructor, how, state) do
    term
    |> IR.parts()
    |> Enum.zip(constructor.fields)
    |> Enum.flat_map_reduce(state, fn {part, {_field, type}}, state ->
      flat(part, type, how, state)
    end)
  end

  defp flat(part, type, how, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:tuple, fields} ->
        case part do
          %IR.Tuple{elements: elements} when length(elements) == length(fields) ->
            elements
            |> Enum.zip(fields)
            |> Enum.flat_map_reduce(state, fn {element, {_field, type}}, state ->
              flat(element, type, how, state)
            end)

          %IR.Wildcard{} ->
            {for(_leaf <- leaves(type, state), do: %IR.Wildcard{}), state}

          record ->
            # A record held whole: its components are named, and the
            # record is said to be the tuple of them.
            {names, state} =
              Enum.map_reduce(fields, state, fn {field, type}, state ->
                {name, state} = fresh(state, variable(field))
                {name, put_type(state, name, type)}
              end)

            parts = Enum.map(names, &%IR.Var{name: &1})
            whole = %IR.Compare{op: :eq, left: record, right: %IR.Tuple{elements: parts}}
            state = %{state | pending: [whole | state.pending]}

            state =
              case record do
                %IR.Var{name: name} -> put_type(state, name, type)
                _other -> state
              end

            parts
            |> Enum.zip(fields)
            |> Enum.flat_map_reduce(state, fn {part, {_field, type}}, state ->
              flat(part, type, how, state)
            end)
        end

      _leaf ->
        {column, state} = leaf(part, type, how, state)
        {[column], state}
    end
  end

  defp leaves(type, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:tuple, fields} -> Enum.flat_map(fields, fn {_field, type} -> leaves(type, state) end)
      _leaf -> [type]
    end
  end

  defp leaf(%IR.Wildcard{} = skip, _type, _how, state), do: {skip, state}
  defp leaf(%IR.Var{name: name} = var, type, _how, state), do: {var, put_type(state, name, type)}

  defp leaf(%struct{} = constant, _type, _how, state) when struct in [IR.Int, IR.Str, IR.Bool],
    do: {constant, state}

  defp leaf(%struct{} = term, type, :pattern, state) when struct in [IR.Construct, IR.Cons] do
    cond do
      is_map_key(state.memo, term) ->
        {Map.fetch!(state.memo, term), state}

      ground?(term) ->
        pending = state.pending
        {id, state} = value(term, type, :compare, %{state | pending: []})
        {id, %{state | pending: pending}}

      true ->
        {name, state} = fresh(state, stem(term))
        var = %IR.Var{name: name}
        pending = state.pending
        {literals, state} = pattern(term, var, type, put_type(%{state | pending: []}, name, type))
        {var, %{state | pending: Enum.reverse(literals) ++ pending}}
    end
  end

  defp leaf(%struct{} = term, type, how, state) when struct in [IR.Construct, IR.Cons, IR.Nil] do
    pending = state.pending
    {id, state} = value(term, type, how, %{state | pending: []})
    {id, %{state | pending: pending}}
  end

  # A computed field has a variable of its own in a relation's column;
  # a hash takes the expression as it is.
  defp leaf(computed, _type, :compare, state), do: {computed, state}

  defp leaf(computed, type, _how, state) do
    {name, state} = fresh(state, "field")
    var = %IR.Var{name: name}
    bind = %IR.Compare{op: :eq, left: var, right: computed}
    {var, put_type(%{state | pending: [bind | state.pending]}, name, type)}
  end

  defp ground?(value), do: Normal.ground?(value)

  # ---------------------------------------------------------------------------
  # Names
  # ---------------------------------------------------------------------------

  defp fresh(state, stem) do
    name = Pass.fresh(stem, state.rule, state.taken)
    {name, %{state | taken: [name | state.taken]}}
  end

  defp stem(%IR.Construct{constructor: name}), do: variable(name)
  defp stem(%IR.Cons{}), do: "list"
  defp stem(_other), do: "value"

  # A name FlowLog's text takes for a variable or a column.
  defp variable(name), do: if(Names.variable?(name), do: name, else: name <> "_")

  defp base(%{type: type, name: name}), do: "#{key(type)}__#{name}"

  # The input that holds the rows of a constructor's values that the
  # solve's inputs hold.
  defp given(constructor), do: base(constructor) <> "__given"

  # The relation that holds the terms of a constructor that rules only
  # compare: each one's id and columns, as a row of the constructor's
  # relation would hold them.
  defp compared_name(constructor), do: base(constructor) <> "__compared"

  # The relation that holds a constructor's rows built at `at`.
  defp built(plan_builders, constructor, at) do
    case Map.get(plan_builders, constructor, []) do
      [_one] -> base(constructor)
      _several -> "#{base(constructor)}__at#{at}"
    end
  end

  # The relation that holds a constructor's rows built at or below
  # `at`, or `nil` when none is.
  defp read(plan_builders, constructor, at) do
    levels = Map.get(plan_builders, constructor, [])

    case Enum.filter(levels, &(&1 <= at)) do
      [] -> nil
      ^levels -> base(constructor)
      [first] -> built(plan_builders, constructor, first)
      below -> "#{base(constructor)}__upto#{List.last(below)}"
    end
  end

  defp final(plan, constructor),
    do: if(is_map_key(plan.builders, constructor), do: base(constructor))

  # ---------------------------------------------------------------------------
  # The lowered program's statements, each with its source
  # ---------------------------------------------------------------------------

  defp statements(plan) do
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
          type <- Schema.reached(schema, plain(field.type)),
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
  # a type with a `limit:`. A type's values are counted whole in its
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
        %IR.Limit{relation: relation, rows: Schema.limit(plan.schema, type)}
      end

    Enum.map(reached ++ limits, &{&1, last})
  end

  defp counted_types(plan) do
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
  defp collides?(plan) do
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
      (Map.keys(plan.builders) ++ Map.keys(plan.compared)) |> Enum.map(& &1.type) |> usort()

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
end
