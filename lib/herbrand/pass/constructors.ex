defmodule Herbrand.Pass.Constructors do
  @moduledoc false

  # Lowers union values and lists to ids and constructor relations, for an
  # engine that holds numbers and strings.
  #
  # A value is held as a 128-bit id computed from its contents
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
  #     type context :: subtype(id128)
  #     relation context__called(id: context, site: symbol, caller: context)
  #
  #     rule [active(called, callee), context__called(called, site, context)] do
  #       active(context, function)
  #       chain_call(function, site, callee)
  #       called = as(hash128("context.called", site, context), context)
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
  #     term's variables (`Herbrand.Pass.Constructors.Hoist`), or, where no such atom binds them,
  #     by the rule itself, beside its own row. A term of constants has its id computed here, and its row
  #     is a fact of the constructor's relation: it is the same value
  #     whatever the rule binds, so nothing is joined to build it. A
  #     fact's terms are facts of the constructors' relations too.
  #   * **Taken apart**: a term as a positive atom's argument, or equal to
  #     a value the rule holds. It is an atom of the constructor's
  #     relation: a join. Every value a relation holds was built by a rule
  #     or a fact, so its rows are there. The constructor's atom stands
  #     after the atom the term is an argument of, or ahead of it where
  #     the literals before bind every field: the term is then looked
  #     up, and its atom joins on the id
  #     (`Herbrand.Pass.Constructors.Rule`).
  #   * **Re-spelled**: a term the body takes apart and the rule spells
  #     again, in its head, in a negated atom or in a comparison, is the
  #     one id.
  #   * **Only compared**: a term of constants as an atom's argument
  #     (positive, negated or counted) or inside a pattern, and any
  #     other term on a side of `!=`. It is its id, a constant, or its
  #     hash, and the rule reads no relation for it: equal ids are
  #     equal values ("Equal ids").
  #   * **Held apart**: a constructor's term with `_` in it on a side of
  #     `!=` says the other side is none the term spells. A union is
  #     closed, so that is a disjunction of matches (`Herbrand.Pass.Constructors.Unspelled`): the
  #     value is of another constructor, or of the term's own with one
  #     field apart from the term's. Nothing is negated. A variable is
  #     of another constructor where its id says so: an id of a union of
  #     several constructors carries its constructor's place in its low
  #     bits (`Herbrand.Values`), so the test is arithmetic on the id,
  #     `(id_low(s) band 15) != 0`, and reads no relation. A rule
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
  # not (`H0703`): into a plain column, by `=`, into a term. Were a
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
  # output does. A constructor such a column's type reaches has an input
  # of its own, `type__constructor__given`, with the constructor's
  # relation's columns, and its rows are rows of the constructor's
  # relation at level 0, beside those the facts build. Whoever gives the
  # solve its inputs gives these too (`Herbrand.Values.encode/2`): a row
  # for each value that stands, at any depth, in an input's row. A given
  # value and one a rule builds from the same contents are then one row
  # under one id, and every rule that takes a value apart finds a given
  # one as it finds a built one.
  #
  # A constructor's given rows are read only where the solve needs the
  # rows themselves (`Herbrand.Pass.Constructors.Plan`): a rule takes a
  # value of it apart, an output may hold one, or its type's values are
  # counted. A value a program only carries, joins on or compares is its
  # id, and no row is read for it.
  #
  # Only an input some output depends on counts: the rows of any other
  # are not read, and its values are given no rows.
  #
  # ## Equal ids
  #
  # An id is 128 bits of a hash of the value's contents
  # (`Herbrand.Values`, "Ids"), and two values are taken never to share
  # one (`docs/herbrand/semantics.md`, "Identity"). So nothing holds two
  # values apart: a term that is only compared is its id and is never
  # built, a constructor's relation is not searched for two rows under
  # one id, and no solve answers that it found some.
  #
  # ## Bounds
  #
  # A list type's `max:` and a type's `bound:` make a solve answer that a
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
  #       length = (id_low(seen) band 255) + 1
  #       length <= 3
  #       list = as(id_with(hash128("names", a, seen), 8, length), names)
  #     end
  #
  #     rule herbrand__bound("names") do
  #       path(a, seen)
  #       edge(a, b)
  #       length = (id_low(seen) band 255) + 1
  #       length > 3
  #     end
  #
  # Nothing longer is ever built, so a recursion that would lengthen a
  # list for ever ends. A length the pass can tell (the tail is a list of
  # constants, or one the rule builds) is tested here, and an engine is
  # asked nothing.
  #
  # A type's `bound:` is a limit on `type__ids`, which holds every value
  # of every constructor of the type, given ones with built ones. A
  # program that builds no value of the type has no such relation: it
  # holds only given values of it, and their number is answered for
  # where they are given (`Herbrand.Pass.Constructors.Plan`). A given
  # list longer than its type's `max:` is refused where the inputs are
  # encoded (`Herbrand.Values.encode/2`), since no id says its length.
  # `type__ids` is complete only after the rules that build the values
  # are, so it stops no recursion. A value of such a type that a rule
  # builds while reading its own recursion is therefore built by a rule
  # of its own and read back by the rule that holds it, which puts the
  # constructor's relation inside the recursion, and that relation is
  # held to the limit too: an engine counts it as it grows, and stops.
  # Either stop is read back as the type (`lowered/2`,
  # `Herbrand.Lowered.stop/2`).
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
  # ## Names
  #
  # The pass reads a flat program, since levels are of the whole
  # program. Where the pass before it wrote an instance's relations
  # with `__` for the dot (`Herbrand.Pass.Names`: `walk__reaches`), the
  # boundary keeps the names the program was written with.
  #
  # ## Where each part is
  #
  # `Plan` lowers every statement and works out, from all of them, which
  # levels build what; `Statements` reads the lowered program off it,
  # and the boundary is read off it here. `Levels` gives each relation
  # its level. One rule is lowered by `Rule`, against a `Context` and
  # through a `Lowering`: `Settle` and `Unspelled` rewrite its
  # equalities and its `!=` first, `Term` gives each term its id and
  # columns, and `Hoist` builds a value ahead of its rule. `Made` names
  # what the pass makes.

  @behaviour Herbrand.Pass

  import Herbrand.Name, only: [key: 1]
  import Herbrand.Pass.Constructors.Made, only: [given: 1, final: 2]

  import Herbrand.Pass.Constructors.Statements,
    only: [statements: 1, counted_types: 1, reached?: 1]

  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Pass.Constructors.Made
  alias Herbrand.Pass.Constructors.Plan
  alias Herbrand.Values.Boundary
  alias Herbrand.Values.Schema

  @bound Made.bound()

  @impl true
  def feature, do: :constructors

  @impl true
  def used?(%IR.Program{statements: statements}), do: Enum.any?(statements, &uses?/1)

  defp uses?(%IR.TypeDecl{} = decl), do: Schema.declares?(decl)
  defp uses?(_other), do: false

  @doc "The name of the output that holds the list types a rule would have built past their bound."
  @spec bound() :: String.t()
  def bound, do: @bound

  @impl true
  def lower(%IR.Program{} = program) do
    %{program: lowered, sources: sources} = lowered(program)
    {lowered, sources}
  end

  @typedoc """
  What one run of the pass answers:

    * `program`, `sources` — the program with no union or list type,
      and where each of its statements came from;
    * `boundary` — what reads the lowered program's answer back as the
      written program's (`Herbrand.Values.decode/2`) and writes the
      written program's inputs as the lowered program's
      (`Herbrand.Values.encode/2`);
    * `counted` — the type whose values each relation the pass holds to
      a type's `bound:` counts, by the relation's name in lower case.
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
  @spec lowered(IR.Program.t(), %{String.t() => String.t()}) :: lowered()
  def lowered(%IR.Program{} = program, written \\ %{}) do
    plan = Plan.build(program, written)
    {statements, sources} = plan |> statements() |> Enum.unzip()

    %{
      program: %IR.Program{statements: statements},
      sources: sources,
      boundary: boundary(plan),
      counted: plan.counted
    }
  end

  defp boundary(%Plan{} = plan) do
    schema = plan.schema

    outputs =
      for %IR.Output{relation: name} <- plan.flat.statements, into: %{} do
        %IR.Relation{fields: fields} = Map.fetch!(plan.relations, key(name))
        {Map.get(plan.written, name, name), {name, Enum.map(fields, &IR.column_type(&1.type))}}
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
          types = Enum.map(fields, &IR.column_type(&1.type)),
          Enum.any?(types, &Schema.holds?(schema, &1)),
          into: %{} do
        {Map.get(plan.written, name, name), {name, types, is_map_key(plan.live, key(name))}}
      end

    %Boundary{
      schema: schema,
      inputs: inputs,
      given: Map.new(plan.given, fn constructor -> {constructor, given(constructor)} end),
      outputs: outputs,
      constructors:
        Map.new(reached, fn type ->
          {type,
           for constructor <- Schema.constructors(schema, type) do
             %{constructor: constructor, relation: final(plan.builders, constructor)}
           end}
        end),
      bound: if(reached?(plan), do: @bound),
      limited: Map.new(plan.joined ++ counted_types(plan)),
      uncounted: plan.uncounted
    }
  end
end
