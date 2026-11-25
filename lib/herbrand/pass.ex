defmodule Herbrand.Pass.Error do
  @moduledoc """
  A program a pass cannot lower.

  The passes are given programs `Herbrand.Check` accepts, whole and
  linked. A pass that meets one that is not raises this, with a message
  that says what it met: a construct the checker refuses (an inline
  relation that reads itself, a term nothing says the type of), or a
  form the pass does not read (an atom that names its arguments).

  It is the caller's program that is at fault, and never the pass: a
  fault of a pass's own raises whatever it raises, and nothing that
  rescues this exception reports one as the program's
  (`Herbrand.FlowLog.prepare/2`).
  """

  defexception [:message]

  @type t :: %__MODULE__{message: String.t()}
end

defmodule Herbrand.Pass do
  @moduledoc """
  The lowering passes, and which of them an engine needs.

  The language has features an engine may not hold. Each such feature
  has one pass, which rewrites a program that uses the feature into a
  program that means the same and does not. The passes run in one fixed
  order, and an engine names the features it holds itself, so `lower/3`
  runs the passes of the others:

  | Feature | Pass | What is left |
  | --- | --- | --- |
  | `:demand` | `Herbrand.Pass.Demand` | each demanded relation's rules with the demand relation's atom ahead of their bodies |
  | `:bindings` | `Herbrand.Pass.Bind` | a member that a binding alone fills, read as the relation it is given |
  | `:instance_names` | `Herbrand.Pass.Names` | an instance's relation under a name with no dot (`walk__reaches`) |
  | `:inline` | `Herbrand.Pass.Inline` | each inline relation's rules, written into its readers |
  | `:range` | `Herbrand.Pass.Range` | a relation of each range's numbers |
  | `:witness` | `Herbrand.Pass.Witness` | lattice relations of one column, joined after their fixpoint |
  | `:prefer` | `Herbrand.Pass.Prefer` | a negation in the next stratum, or of what decides a recursive one below it |
  | `:constructors` | `Herbrand.Pass.Constructors` | ids, and a relation for each constructor |
  | `:closed` | `Herbrand.Pass.Closed` | a closed type as the subtype of `symbol` it is, its members left out |
  | `:sealed` | `Herbrand.Pass.Sealed` | a sealed subtype as the subtype it is, its makers left out |

  A pass reads a program with no component in it: the checker
  instantiates a program's components as it elaborates it
  (`Herbrand.Elaborated`), so an instance's relation is a relation
  like any other, named `walk.reaches`, and each binding of an instance
  is the rule it stands for.

  The reference engine (`Herbrand.Reference`) holds every feature: it
  evaluates each from its definition in `docs/herbrand/semantics.md`,
  not through a pass, so that a pass is held to the definition by
  running a program both ways. An inline relation's definition is a
  rewriting, and the reference engine makes the plainest one that says
  it (`Herbrand.Reference.Inline`: each atom as its rules' bodies with
  an equality for each column, a negated predicate as each rule holding
  in no way), by no code of `Herbrand.Pass.Inline`, which is held to
  it. A demanded relation (`demand:`, `Herbrand.Pass.Demand`) and a
  preference inside a recursion (`Herbrand.Pass.Decided`) it holds
  itself too: it derives a demanded relation at the keys its demand
  relation holds, and solves the recursion in rounds that keep what the
  preference keeps. (The checker reads a demanded relation's rules and
  an inline relation's through the passes, and asks the decided pass
  which preferences stand.)

  FlowLog holds none. It is given text, and its text declares no name
  with a dot: an instance's relation is named with two underscores
  (`walk__reaches`), and an output keeps the file its dotted name has
  (`walk.reaches.csv`). `flat_name/1` is that name. The rule a binding
  stands for is a rule any engine solves, at the cost of a relation
  that copies another: for an engine that does not ask for it, a member
  that a binding alone fills is read as the relation it is given and is
  gone from the program, so nothing can ask for it by name.

  Lowering union values and lists takes options, how ids are computed
  (`t:Herbrand.Values.id_option/0`), and has a second half: the
  lowered program answers ids, which `Herbrand.Values.decode/2` reads
  back as values with the boundary `lower/3` answers beside the program
  (`Herbrand.Lowered`).

  A pass is given a program `Herbrand.Check` accepts, and the program it
  gives back is one too. One it cannot lower raises `Herbrand.Pass.Error`. The checker reads the program as written, so
  what it reports is at the construct the author wrote, never at a rule
  a pass made.

  ## A limit reached in a lowered program

  A lowered program's limits are on relations a pass may have made: a
  witness relation's rows are counted where its values are solved
  (`Herbrand.Pass.Witness`), and the values of a type with a `bound:`
  are counted in relations of the constructor pass. An engine that
  stops at one names the relation it counted. `Herbrand.Lowered.stop/2`
  reads that name back as the written program's answer: the relation
  the program limits, or the type whose bound was reached.

  ## Where a lowered statement came from

  Every pass says, for each statement it leaves, which top-level
  statement of the program it was given that one was made from.
  Lowering a linked program (`Herbrand.Link.Linked`) therefore keeps
  each statement's module, and the lowered program can still be written
  as its modules' files (`Herbrand.FlowLog.Emit.files/2`):

    * what replaces a statement stands where it stood: a relation and
      the relations a witness or a preference makes for it, a rule and
      the rules it becomes with an inline relation written in;
    * what an instance of a component declares and derives stands where
      the instance is made (its `instance` line), in that module, as
      do the rules its bindings stand for;
    * a relation made for a range stands with the rule that holds the
      range, and a type's powers of two with the first such rule;
    * an inline relation nothing reads as a relation is gone, with its
      rules, and its module's file says nothing of it.

  A linked program's statements are left in the order of what they came
  from, so the lowered program is the program its modules' files spell
  when read in order. A program that is not linked keeps the order its
  passes give it, which for a program with instances is every
  declaration ahead of the rules (`Herbrand.Program.flat/1`).

  ## Generated names

  A relation a pass makes is named for the relation it serves, with a
  suffix after two underscores: `chain_at__tier0`, `nearest__value`.
  `Herbrand.Check` refuses a program that declares a relation under a
  name a pass will make (`H1115`), so no generated name meets a written
  one. A constructor's relations are named for its type
  (`context__called`), and what else the constructor pass makes is
  named `herbrand__...`; a program with a union or list type declares
  no relation and no type under either (`H1115`).

  ## Stability

  Documented, not promised: what lowering makes (the relations' names,
  the passes and their order) follows the language and the engine. While
  Herbrand is 0.x a minor release may change it; a caller pins
  `~> 0.1.0` (see `Herbrand`, "What is promised").
  """

  alias Herbrand.Elaborated
  alias Herbrand.IR
  alias Herbrand.Link.Origins
  alias Herbrand.Lowered
  alias Herbrand.Pass.Bind
  alias Herbrand.Pass.Closed
  alias Herbrand.Pass.Constructors
  alias Herbrand.Pass.Demand
  alias Herbrand.Pass.Inline
  alias Herbrand.Pass.Names
  alias Herbrand.Pass.Prefer
  alias Herbrand.Pass.Range
  alias Herbrand.Pass.Sealed
  alias Herbrand.Pass.Witness
  alias Herbrand.Values.Resolve

  @typedoc "A feature of the language that a pass lowers."
  @type feature ::
          :demand
          | :bindings
          | :instance_names
          | :inline
          | :range
          | :witness
          | :prefer
          | :constructors
          | :closed
          | :sealed

  @typedoc "An engine whose features are known here."
  @type engine :: :reference | :flowlog

  @typedoc """
  For each top-level statement of a lowered program, the index of the
  statement of the program before that it was made from.
  """
  @type sources :: [non_neg_integer()]

  @doc "The feature the pass lowers."
  @callback feature() :: feature()

  @doc "Whether the program uses the feature."
  @callback used?(IR.Program.t()) :: boolean()

  @doc """
  The program without the feature, and where each of its top-level
  statements came from.
  """
  @callback lower(IR.Program.t()) :: {IR.Program.t(), sources()}

  # In the order they run.
  @passes [
    Demand,
    Bind,
    Names,
    Inline,
    Range,
    Witness,
    Prefer,
    Constructors,
    Closed,
    Sealed
  ]

  @engines %{
    reference: [
      :demand,
      :bindings,
      :instance_names,
      :inline,
      :range,
      :witness,
      :prefer,
      :constructors,
      :closed,
      :sealed
    ],
    flowlog: []
  }

  @doc "The passes, in the order they run."
  @spec passes() :: [module(), ...]
  def passes, do: @passes

  @doc "The features an engine holds, and so needs no pass for."
  @spec features(engine()) :: [feature()]
  def features(engine) when is_map_key(@engines, engine), do: Map.fetch!(@engines, engine)

  # The features a program uses, in the order of their passes: of an
  # elaborated program, or of a program with no component in it (a
  # lowered one), which is read as holding no binding.
  @doc false
  @spec used(Elaborated.t() | IR.Program.t()) :: [feature()]
  def used(%Elaborated{} = elaborated), do: Enum.map(using(elaborated), & &1.feature())

  def used(%IR.Program{statements: statements} = program) do
    for %struct{} <- statements, struct in [IR.Component, IR.Init] do
      raise ArgumentError,
            "the program holds a component or an instance; the features of a program are " <>
              "told of it elaborated (`Herbrand.Check.check/2`)"
    end

    used(%Elaborated{program: program})
  end

  # The passes of the features a program uses.
  defp using(%Elaborated{program: program, bindings: bindings}) do
    for pass <- @passes, if(pass == Bind, do: bindings != [], else: pass.used?(program)), do: pass
  end

  @doc """
  An elaborated program (`Herbrand.Check.check/2`; a lowered program
  as `Herbrand.Lowered.elaborated/1` gives it) lowered for an engine, or for whatever holds the given
  features: every feature it uses and the engine does not hold is
  rewritten away, each by its pass, in the passes' order. A program that
  uses none of them is lowered to itself.

  The answer is everything one run of the passes says
  (`Herbrand.Lowered`): the program, where each statement was written
  (for a linked program, each with the origin of the statement it was
  made from), how values cross to ids and back, and what a limit of the
  lowered program is of the written one.

  Any other program raises `ArgumentError`: a pass is given an
  elaborated program and no other, and nothing here checks one.

  `opts` are the constructor pass's (`t:Herbrand.Values.id_option/0`,
  `t:Herbrand.Values.given_option/0`), and the pass's alone.
  """
  @spec lower(Elaborated.t(), engine() | [feature()], [Constructors.option()]) ::
          Lowered.t()
  def lower(program, engine, opts \\ [])

  def lower(program, engine, opts) when is_atom(engine),
    do: lower(program, features(engine), opts)

  def lower(%Elaborated{} = elaborated, held, opts) when is_list(held) do
    case held -- features(:reference) do
      [] ->
        lowered(elaborated, held, opts)

      unknown ->
        raise ArgumentError,
              "#{inspect(unknown)} names no feature of the language; the features are " <>
                inspect(features(:reference))
    end
  end

  def lower(other, held, _opts) when is_list(held),
    do: Elaborated.required!(other, "Herbrand.Pass.lower/3")

  defp lowered(%Elaborated{program: program, origins: origins} = elaborated, held, opts) do
    %IR.Program{statements: written} = program
    passes = needed(elaborated, held)

    # Each statement beside the index of the written statement it came
    # from, and what the passes so far say of the lowering.
    start = %{
      program: program,
      from: Enum.to_list(0..(length(written) - 1)//1),
      made: %{bindings: elaborated.bindings}
    }

    %{program: lowered, from: from, made: made} =
      Enum.reduce(passes, start, fn pass, %{program: program, from: from} = state ->
        {lowered, sources, made} = run(pass, program, opts, state.made)
        from = List.to_tuple(from)

        %{
          program: lowered,
          from: Enum.map(sources, &elem(from, &1)),
          made: Map.merge(state.made, made)
        }
      end)

    if passes != [], do: lowered |> distinct!() |> collisions_apart!()

    # A program with instances declares what they hold ahead of its
    # rules (`Herbrand.Program.flat/1`). Put back in the order of what
    # each statement came from, a linked program is its modules' files
    # read in order (`Herbrand.FlowLog.Emit.files/2`); what one
    # statement became keeps the order its pass gave it. A program
    # linked from no module keeps the order its passes give it.
    {statements, from} =
      if origins == nil do
        {lowered.statements, from}
      else
        lowered.statements
        |> Enum.zip(from)
        |> Enum.sort_by(fn {_statement, index} -> index end)
        |> Enum.unzip()
      end

    lowered = %{lowered | statements: statements}

    %Lowered{
      program: lowered,
      origins: origins && Origins.select(origins, from),
      sources: from,
      boundary: made[:boundary],
      stops: stops(program, lowered, Map.get(made, :counted, %{}), Witness in passes)
    }
  end

  # What each limit of the lowered program is of the written one: the
  # bound of the type whose values the limited relation counts
  # (`Herbrand.Pass.Constructors`), or the limit of the relation the
  # program limits.
  defp stops(%IR.Program{} = written, %IR.Program{statements: statements}, counted, witnesses?) do
    case for(%IR.Limit{relation: relation} <- statements, do: relation) do
      [] ->
        %{}

      limited ->
        declared =
          for %IR.Relation{name: name} = relation <- written.statements,
              into: %{},
              do: {Lowered.key(name), relation}

        Map.new(limited, fn relation ->
          stop =
            case Map.fetch(counted, Herbrand.Name.key(relation)) do
              {:ok, type} -> {:bound, type}
              :error -> {:limit, limited(declared, relation, witnesses?)}
            end

          {Lowered.key(relation), stop}
        end)
    end
  end

  # The relation of the program as written that a limit on `relation` of
  # the lowered program is the limit of, by the name the program
  # declares it with: an instance's relation as `instance.relation`,
  # whatever name the lowering gave it, and a witness relation for the
  # relation that counts its rows.
  defp limited(declared, relation, witnesses?) do
    key = Lowered.key(relation)
    stem = if witnesses?, do: Witness.counted(key)

    case declared do
      %{^key => %{name: name}} ->
        name

      %{^stem => %{name: name, fields: fields}} ->
        # Only a relation with witnesses has its rows counted elsewhere.
        if Enum.any?(fields, &match?(%IR.Field{type: {:witness, _type}}, &1)),
          do: name,
          else: relation

      _made_by_a_pass ->
        relation
    end
  end

  # A lowered program declares each relation once. The passes name what
  # they make for what they lower (`near__value`, `shape__circle`), and
  # the checker refuses the written names it knows a pass will make
  # (`H1115`, `H1115`); this holds every name a pass made to every other,
  # so that two relations of one name are a refusal here and never one
  # relation of both their rows in an engine.
  @doc false
  @spec distinct!(IR.Program.t()) :: IR.Program.t()
  def distinct!(%IR.Program{statements: statements} = program) do
    for {_key, [first, _second | _]} <-
          statements
          |> Enum.flat_map(fn
            %IR.Relation{name: name} -> [name]
            _other -> []
          end)
          |> Enum.group_by(&Herbrand.Name.key/1)
          |> Enum.sort() do
      raise Herbrand.Pass.Error,
            "the lowered program declares the relation `#{first}` twice: a name lowering " <>
              "makes for one relation or type of the program is the name of another it " <>
              "makes or of one the program declares; name one of them otherwise"
    end

    program
  end

  # The output of collisions is derived outside any recursion. An
  # engine a limit stops ends every recursion where it is and derives
  # the rest of the program once, and the collisions it writes then are
  # read as every collision among the rows it holds
  # (`Herbrand.FlowLog.answer/2`). A recursion that began after the stop
  # holds its first round only, so collisions derived in one could miss
  # two values that are both there. The constructor pass writes them as
  # joins of the constructors' relations, which nothing of a constructor
  # reads back; a lowering that changed that would be a fault here, and
  # is refused as one, not as the caller's program.
  @doc false
  @spec collisions_apart!(IR.Program.t()) :: IR.Program.t()
  def collisions_apart!(%IR.Program{statements: statements} = program) do
    collision = Herbrand.Name.key(Constructors.collision())

    reads =
      for %IR.Rule{heads: heads, body: body} <- statements,
          %IR.Atom{relation: head} <- heads,
          {_how, read} <- IR.body_references(body),
          reduce: %{} do
        reads ->
          Map.update(reads, Herbrand.Name.key(head), [Herbrand.Name.key(read)], fn others ->
            [Herbrand.Name.key(read) | others]
          end)
      end

    if Herbrand.Graph.reaches?(Map.get(reads, collision, []), collision, reads) do
      raise "the lowered program derives `#{Constructors.collision()}` inside a recursion: " <>
              "an engine stopped at a limit would write only the first round of it, and a " <>
              "stop read from it could miss two values under one id"
    end

    program
  end

  @doc """
  The name an instance's relation has in a program lowered for an
  engine of text (`Herbrand.Pass.Names`): `walk.reaches` is
  `walk__reaches`. A relation of no instance keeps its name.
  """
  @spec flat_name(String.t()) :: String.t()
  defdelegate flat_name(relation), to: Names, as: :flat

  # A pass's program and sources, and what else it says of the lowering.
  # The constructor pass names what it answers as the program declares
  # it, so it is told the names the pass before it wrote otherwise.
  defp run(Constructors, program, opts, made) do
    %{program: lowered, sources: sources} =
      made = Constructors.lowered(program, opts, Map.get(made, :written, %{}))

    {lowered, sources, Map.take(made, [:boundary, :counted])}
  end

  defp run(Bind, program, _opts, %{bindings: bindings}) do
    {lowered, sources} = Bind.lower(program, bindings)
    {lowered, sources, %{}}
  end

  defp run(Names, program, _opts, _made) do
    {lowered, sources} = Names.lower(program)
    {lowered, sources, %{written: Names.written(program)}}
  end

  # An inline relation's rule is written into readers that ask for
  # other columns than its own, so a term of a name two unions declare
  # says which it is of before any is.
  defp run(Inline, program, _opts, _made) do
    {lowered, sources} = program |> Resolve.program() |> Inline.lower()
    {lowered, sources, %{}}
  end

  defp run(pass, program, _opts, _made) do
    {lowered, sources} = pass.lower(program)
    {lowered, sources, %{}}
  end

  # Each pass leaves the features of the passes after it as they are,
  # so what is needed can be told before any has run.
  defp needed(%Elaborated{program: program} = elaborated, held) do
    needed = for pass <- using(elaborated), pass.feature() not in held, do: pass

    # The constructor pass names relations for the program's types and
    # relations, and reads a program whose names have no dot, whether
    # or not the engine takes one.
    if Constructors in needed and Names not in needed and Names.used?(program),
      do: Enum.filter(@passes, &(&1 == Names or &1 in needed)),
      else: needed
  end

  # The helpers below are the passes' own (`@doc false`).

  # Rewrites a program a statement at a time: `fun` is given each
  # statement with its id, and answers the statements that take its
  # place. Answers the program and its sources.
  @doc false
  @spec rewrite(IR.Program.t(), (IR.statement(), IR.id() -> [IR.statement()])) ::
          {IR.Program.t(), sources()}
  def rewrite(%IR.Program{statements: statements}, fun) when is_function(fun, 2) do
    {statements, sources} =
      statements
      |> Enum.with_index()
      |> Enum.flat_map(fn {statement, index} ->
        Enum.map(fun.(statement, [index]), &{&1, index})
      end)
      |> Enum.unzip()

    {%IR.Program{statements: statements}, sources}
  end

  # A rule as the rules it stands for, one for each head and each
  # alternative of its body, none holding a disjunction. A rule of one
  # head and one conjunction is itself, and a rule that holds a
  # disjunction of no alternative stands for none.
  @doc false
  @spec conjunctive(IR.Rule.t()) :: [IR.Rule.t()]
  def conjunctive(%IR.Rule{heads: heads, body: body} = rule) do
    for head <- heads, literals <- alternatives(body), do: %{rule | heads: [head], body: literals}
  end

  defp alternatives(literals) do
    Enum.reduce(literals, [[]], fn
      %IR.Or{alternatives: nested}, bodies ->
        for body <- bodies, alternative <- nested, more <- alternatives(alternative) do
          body ++ more
        end

      literal, bodies ->
        Enum.map(bodies, &(&1 ++ [literal]))
    end)
  end

  # A variable name no expression of the rule holds, made from `stem`:
  # the stem itself, or the stem and the least number that makes it new.
  # `taken` holds names already given out for the rule. With `nil` for
  # the rule (one not yet built), only `taken` is in the way.
  @doc false
  @spec fresh(String.t(), IR.Rule.t() | nil, [String.t()]) :: String.t()
  def fresh(stem, rule, taken \\ [])

  def fresh(stem, nil, taken), do: unused(stem, taken)

  def fresh(stem, %IR.Rule{heads: heads, body: body}, taken) do
    unused(
      stem,
      Enum.flat_map(heads, &atom_vars/1) ++ Enum.flat_map(body, &literal_vars/1) ++ taken
    )
  end

  defp unused(stem, used) do
    used = Map.from_keys(used, true)

    0
    |> Stream.iterate(&(&1 + 1))
    |> Stream.map(fn
      0 -> stem
      n -> "#{stem}#{n}"
    end)
    |> Enum.find(&(not is_map_key(used, &1)))
  end

  # Every variable a rule names, each as often as it is named,
  # aggregates' included.
  @doc false
  @spec variables(IR.Rule.t()) :: [String.t()]
  def variables(%IR.Rule{heads: heads, body: body}),
    do: Enum.flat_map(heads, &atom_vars/1) ++ Enum.flat_map(body, &literal_vars/1)

  defp atom_vars(%IR.Atom{args: args}), do: args |> IR.values() |> Enum.flat_map(&expr_vars/1)

  defp literal_vars(%IR.Atom{} = atom), do: atom_vars(atom)
  defp literal_vars(%IR.Not{literal: literal}), do: literal_vars(literal)

  defp literal_vars(%IR.Or{alternatives: alternatives}),
    do: alternatives |> Enum.concat() |> Enum.flat_map(&literal_vars/1)

  defp literal_vars(%{left: left, right: right}), do: expr_vars(left) ++ expr_vars(right)

  defp expr_vars(%IR.Var{name: name}), do: [name]
  defp expr_vars(%IR.BinOp{left: left, right: right}), do: expr_vars(left) ++ expr_vars(right)
  defp expr_vars(%IR.Call{args: args}), do: Enum.flat_map(args, &expr_vars/1)
  defp expr_vars(%IR.Tuple{elements: elements}), do: Enum.flat_map(elements, &expr_vars/1)
  defp expr_vars(%IR.Cast{expr: inner}), do: expr_vars(inner)

  defp expr_vars(%struct{} = term) when struct in [IR.Construct, IR.Cons],
    do: term |> IR.parts() |> Enum.flat_map(&expr_vars/1)

  defp expr_vars(%IR.Aggregate{target: target, body: body}),
    do: if(target, do: expr_vars(target), else: []) ++ Enum.flat_map(body, &literal_vars/1)

  defp expr_vars(_constant), do: []
end
