defmodule Herbrand.Pass.Error do
  @moduledoc """
  A program a pass cannot lower.

  The passes are given programs `Herbrand.Check` accepts, whole and
  linked. A pass that meets one that is not raises this, with a message
  that says what it met: a construct the checker refuses (an inline
  relation that reads itself, a term nothing says the type of), or a
  form the pass does not read (a component not yet instantiated, an
  atom that names its arguments).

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
  order, and an engine names the features it holds itself, so `lower/2`
  runs the passes of the others:

  | Feature | Pass | What is left |
  | --- | --- | --- |
  | `:demand` | `Herbrand.Pass.Demand` | each demanded relation's rules with the demand relation's atom ahead of their bodies |
  | `:components` | `Herbrand.Pass.Instantiate` | every instance's statements, at the top level |
  | `:bindings` | `Herbrand.Pass.Bind` | the rule each binding of an instance stands for |
  | `:inline` | `Herbrand.Pass.Inline` | each inline relation's rules, written into its readers |
  | `:range` | `Herbrand.Pass.Range` | a relation of each range's numbers |
  | `:witness` | `Herbrand.Pass.Witness` | lattice relations of one column, joined after their fixpoint |
  | `:prefer` | `Herbrand.Pass.Prefer` | a negation in the next stratum, or of what decides a recursive one below it |
  | `:constructors` | `Herbrand.Pass.Constructors` | ids, and a relation for each constructor |
  | `:closed` | `Herbrand.Pass.Closed` | a closed type as the subtype of `symbol` it is, its members left out |
  | `:sealed` | `Herbrand.Pass.Sealed` | a sealed subtype as the subtype it is, its makers left out |

  The reference engine (`Herbrand.Reference`) holds every feature: it
  evaluates each from its definition in `docs/herbrand/semantics.md`,
  not through a pass, so that a pass is held to the definition by
  running a program both ways. FlowLog holds components, and not what
  an instance gives its members (`Herbrand.IR.Init`): where its
  components are left as written, each binding is left as its rule,
  and where a pass instantiates them, a member that a binding alone
  fills is read as the relation it is given and is gone from the
  program, so nothing can ask for it by name. An inline
  relation is the one feature whose definition is the rewriting
  itself, so the reference engine reads a program with its inline
  relations written in, by `Herbrand.Pass.Inline` too: that pass is
  held instead to the program with `inline:` taken off, which means
  the same wherever every inline relation stands alone. A demanded
  relation is defined by rewriting too (`demand:`, `Herbrand.Pass.Demand`):
  every reader of a program, the checker and the reference engine
  among them, reads its rules with their guard written in, and the
  pass is held to the reference engine's answer for the program with
  the guards written by hand.

  The passes for inline relations and ranges read a program with no
  component, and a program with both has its components instantiated
  first, whichever engine it is lowered for. An engine that holds
  components is given text, and FlowLog's text declares no name with a
  dot: for such an engine an instance's relation is named with two
  underscores (`walk__reaches`), and an output keeps the file its dotted
  name has (`walk.reaches.csv`). `flat_name/1` is that name.

  Lowering union values and lists takes options, how ids are computed
  (`t:Herbrand.Values.id_option/0`), and has a second half: the
  lowered program answers ids, which `Herbrand.Values.decode/2` reads
  back as values with what `boundary/3` says of the program.

  A pass is given a program `Herbrand.Check` accepts, and the program it
  gives back is one too. One it cannot lower raises `Herbrand.Pass.Error`. The checker reads the program as written, so
  what it reports is at the construct the author wrote, never at a rule
  a pass made.

  ## A limit reached in a lowered program

  A lowered program's limits are on relations a pass may have made: a
  witness relation's rows are counted where its values are solved
  (`Herbrand.Pass.Witness`), and the values of a type with a `limit:`
  are counted in relations of the constructor pass. An engine that
  stops at one names the relation it counted. `refusal/4` reads that
  name back as the written program's answer: the relation the program
  limits, or the type whose bound was reached.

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
      do the rules its bindings stand for, and the component is left
      where no instance needs it;
    * a relation made for a range stands with the rule that holds the
      range, and a type's powers of two with the first such rule;
    * an inline relation nothing reads as a relation is gone, with its
      rules, and its module's file says nothing of it.

  A linked program's statements are left in the order of what they came
  from, so the lowered program is the program its modules' files spell
  when read in order. A program that is not linked keeps the order its
  passes give it, which for instantiated components is every
  declaration ahead of the rules.

  ## Generated names

  A relation a pass makes is named for the relation it serves, with a
  suffix after two underscores: `chain_at__tier0`, `nearest__value`.
  `Herbrand.Check` refuses a program that declares a relation under a
  name a pass will make (`H090`), so no generated name meets a written
  one. A constructor's relations are named for its type
  (`context__called`), and what else the constructor pass makes is
  named `herbrand__...`; a program with a union or list type declares
  no relation and no type under either (`H111`).

  ## Stability

  Documented, not promised: what lowering makes (the relations' names,
  the passes and their order) follows the language and the engine. While
  Herbrand is 0.x a minor release may change it; a caller pins
  `~> 0.1.0` (see `Herbrand`, "What is promised").
  """

  alias Herbrand.IR
  alias Herbrand.Link.Linked
  alias Herbrand.Link.Origins
  alias Herbrand.Pass.Bind
  alias Herbrand.Pass.Closed
  alias Herbrand.Pass.Constructors
  alias Herbrand.Pass.Demand
  alias Herbrand.Pass.Inline
  alias Herbrand.Pass.Instantiate
  alias Herbrand.Pass.Prefer
  alias Herbrand.Pass.Range
  alias Herbrand.Pass.Sealed
  alias Herbrand.Pass.Witness
  alias Herbrand.Values.Resolve

  @typedoc "A feature of the language that a pass lowers."
  @type feature ::
          :demand
          | :components
          | :bindings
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
    Instantiate,
    Bind,
    Inline,
    Range,
    Witness,
    Prefer,
    Constructors,
    Closed,
    Sealed
  ]

  # The passes that read a program with no component in it.
  @flat [Inline, Range]

  # What joins an instance's name to its relation's where a program
  # lowered for an engine of text has its components instantiated.
  @flat_separator "__"

  @engines %{
    reference: [
      :demand,
      :components,
      :bindings,
      :inline,
      :range,
      :witness,
      :prefer,
      :constructors,
      :closed,
      :sealed
    ],
    flowlog: [:components]
  }

  @doc "The passes, in the order they run."
  @spec passes() :: [module(), ...]
  def passes, do: @passes

  @doc "The features an engine holds, and so needs no pass for."
  @spec features(engine()) :: [feature()]
  def features(engine) when is_map_key(@engines, engine), do: Map.fetch!(@engines, engine)

  # The features a program uses, in the order of their passes.
  @doc false
  @spec used(IR.Program.t()) :: [feature()]
  def used(%IR.Program{} = program),
    do: for(pass <- @passes, pass.used?(program), do: pass.feature())

  @doc """
  The program lowered for an engine, or for whatever holds the given
  features: every feature it uses and the engine does not hold is
  rewritten away, each by its pass, in the passes' order. A program that
  uses none of them is returned as it is.

  A linked program comes back linked, each statement with the origin of
  the statement it was made from.

  `opts` are the constructor pass's (`t:Herbrand.Values.id_option/0`,
  `t:Herbrand.Values.given_option/0`), and the pass's alone.
  """
  @spec lower(IR.Program.t(), engine() | [feature()], [Constructors.option()]) ::
          IR.Program.t()
  @spec lower(Linked.t(), engine() | [feature()], [Constructors.option()]) :: Linked.t()
  def lower(program, engine, opts \\ [])

  def lower(program, engine, opts) when is_atom(engine),
    do: lower(program, features(engine), opts)

  def lower(%IR.Program{} = program, held, opts) when is_list(held) do
    case needed(program, held) do
      [] ->
        program

      passes ->
        passes
        |> Enum.reduce(program, fn pass, program ->
          {lowered, _sources} = run(pass, program, opts, held)
          lowered
        end)
        |> distinct!()
        |> collisions_apart!()
    end
  end

  def lower(%Linked{program: %IR.Program{statements: written}} = linked, held, opts)
      when is_list(held) do
    # Each statement beside the index of the written statement it came from.
    start = Enum.to_list(0..(length(written) - 1)//1)

    {lowered, from} =
      Enum.reduce(needed(linked.program, held), {linked.program, start}, fn pass,
                                                                            {program, from} ->
        {lowered, sources} = run(pass, program, opts, held)
        from = List.to_tuple(from)
        {lowered, Enum.map(sources, &elem(from, &1))}
      end)

    # A pass that instantiates components declares what the instances
    # hold ahead of the rules. Put back in the order of what each
    # statement came from, the program is its modules' files read in
    # order (`Herbrand.FlowLog.Emit.files/2`); what one statement
    # became keeps the order its pass gave it.
    {statements, from} =
      lowered.statements
      |> Enum.zip(from)
      |> Enum.sort_by(fn {_statement, index} -> index end)
      |> Enum.unzip()

    if lowered != linked.program, do: lowered |> distinct!() |> collisions_apart!()

    %{
      linked
      | program: %{lowered | statements: statements},
        origins: origins(linked.origins, from)
    }
  end

  # A lowered program declares each relation once. The passes name what
  # they make for what they lower (`near__value`, `shape__circle`), and
  # the checker refuses the written names it knows a pass will make
  # (`H090`, `H111`); this holds every name a pass made to every other,
  # so that two relations of one name are a refusal here and never one
  # relation of both their rows in an engine.
  @doc false
  @spec distinct!(IR.Program.t()) :: IR.Program.t()
  def distinct!(%IR.Program{statements: statements} = program) do
    scopes = [statements | for(%IR.Component{body: body} <- statements, do: body)]

    for scope <- scopes,
        {_key, [first, _second | _]} <-
          scope
          |> Enum.flat_map(fn
            %IR.Relation{name: name} -> [name]
            _other -> []
          end)
          |> Enum.group_by(&String.downcase/1)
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
    collision = String.downcase(Constructors.collision())
    scopes = [statements | for(%IR.Component{body: body} <- statements, do: body)]

    reads =
      for scope <- scopes,
          %IR.Rule{heads: heads, body: body} <- scope,
          %IR.Atom{relation: head} <- heads,
          {_how, read} <- IR.body_references(body),
          reduce: %{} do
        reads ->
          Map.update(reads, String.downcase(head), [String.downcase(read)], fn others ->
            [String.downcase(read) | others]
          end)
      end

    if reaches?(reads, Map.get(reads, collision, []), collision, %{}) do
      raise "the lowered program derives `#{Constructors.collision()}` inside a recursion: " <>
              "an engine stopped at a limit would write only the first round of it, and a " <>
              "stop read from it could miss two values under one id"
    end

    program
  end

  # Whether `target` is among `frontier` or what its relations read, at
  # any depth.
  defp reaches?(_reads, [], _target, _seen), do: false
  defp reaches?(_reads, [target | _rest], target, _seen), do: true

  defp reaches?(reads, [relation | rest], target, seen) when is_map_key(seen, relation),
    do: reaches?(reads, rest, target, seen)

  defp reaches?(reads, [relation | rest], target, seen) do
    reaches?(reads, Map.get(reads, relation, []) ++ rest, target, Map.put(seen, relation, true))
  end

  @doc """
  What a limit reached in the lowered program is of the program as
  written: `relation` is the relation an engine names as it stops, and
  the answer is `{:limit, name}`, the relation of the written program
  whose limit that is, or `{:bound, type}` when the relation counts the
  values of a type that limits them (`Herbrand.Pass.Constructors`).

  `engine` and `opts` are those the program was lowered with (`lower/3`).
  """
  @spec refusal(IR.Program.t(), String.t(), engine() | [feature()], [Constructors.option()]) ::
          {:limit, String.t()} | {:bound, String.t()}
  def refusal(program, relation, engine \\ :flowlog, opts \\ [])

  def refusal(program, relation, engine, opts) when is_atom(engine),
    do: refusal(program, relation, features(engine), opts)

  def refusal(%IR.Program{} = program, relation, held, opts)
      when is_binary(relation) and is_list(held) do
    passes = needed(program, held)

    bound =
      if Constructors in passes,
        do:
          program
          |> before_constructors(passes, opts, held)
          |> Constructors.bounded(relation, opts)

    if bound != nil,
      do: {:bound, bound},
      else: {:limit, limited(program, relation, Witness in passes)}
  end

  # The relation of the program as written that a limit on `relation` of
  # the lowered program is the limit of, by the name the program
  # declares it with: an instance's relation as `instance.relation`,
  # whatever name the lowering gave it, and a witness relation for the
  # relation that counts its rows.
  defp limited(program, relation, witnesses?) do
    %{relations: relations} = Herbrand.Program.instantiate(program)
    written = Map.new(relations, &{String.downcase(flat_name(&1.name)), &1})
    key = String.downcase(flat_name(relation))
    stem = if witnesses?, do: Witness.counted(key)

    case written do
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

  @doc """
  What reads the lowered program's answer back as the values of the
  program as written (`Herbrand.Values.decode/2`), or `nil` when
  lowering leaves the program's values to the engine: for an engine
  that holds them, and for a program with no union or list type.

  `engine` and `opts` are those the program was lowered with (`lower/3`).
  """
  @spec boundary(IR.Program.t(), engine() | [feature()], [Constructors.option()]) ::
          Herbrand.Values.Boundary.t() | nil
  def boundary(program, engine \\ :flowlog, opts \\ [])

  def boundary(program, engine, opts) when is_atom(engine),
    do: boundary(program, features(engine), opts)

  def boundary(%IR.Program{} = program, held, opts) when is_list(held) do
    passes = needed(program, held)

    if Constructors in passes,
      do: program |> before_constructors(passes, opts, held) |> Constructors.boundary(opts)
  end

  # The constructor pass reads the program the passes before it leave:
  # an inline relation's rule written into its reader, where the reader
  # says what types its values are of, and each relation under the name
  # it has by then.
  defp before_constructors(program, passes, opts, held) do
    Enum.reduce(passes -- [Constructors], program, fn pass, program ->
      {lowered, _sources} = run(pass, program, opts, held)
      lowered
    end)
  end

  @doc """
  The name an instance's relation has in a program lowered for an
  engine that holds components, where a pass before had to instantiate
  them: `walk.reaches` is `walk__reaches`. A relation of no instance
  keeps its name.
  """
  @spec flat_name(String.t()) :: String.t()
  def flat_name(relation) when is_binary(relation),
    do: String.replace(relation, ".", @flat_separator)

  defp run(Constructors, program, opts, _held), do: Constructors.lower(program, opts)

  # An engine that holds components reads a program's text, which names
  # no relation with a dot.
  defp run(Instantiate, program, _opts, held) do
    if :components in held,
      do: Instantiate.traced!(program, separator: @flat_separator, bindings: :read),
      else: Instantiate.lower(program)
  end

  # An inline relation's rule is written into readers that ask for
  # other columns than its own, so a term of a name two unions declare
  # says which it is of before any is.
  defp run(Inline, program, _opts, _held), do: program |> Resolve.program() |> Inline.lower()

  defp run(pass, program, _opts, _held), do: pass.lower(program)

  # Each pass leaves the features of the passes after it as they are,
  # so what is needed can be told before any has run.
  defp needed(program, held) do
    needed = for pass <- @passes, pass.feature() not in held, pass.used?(program), do: pass

    # A pass that reads a flat program has the components instantiated
    # first, whether or not the engine holds them.
    # So has a preference derived inside a recursion.
    flat? = Enum.any?(needed, &(&1 in @flat)) or (Prefer in needed and Prefer.recursive?(program))

    # In the passes' order: a demanded relation's guards are written
    # before the instances are made.
    if flat? and Instantiate not in needed and Instantiate.used?(program),
      do: Enum.filter(@passes, &(&1 == Instantiate or &1 in needed)),
      else: needed
  end

  defp origins(%Origins{statements: statements} = origins, sources),
    do: %{origins | statements: sources |> Enum.map(&elem(statements, &1)) |> List.to_tuple()}

  # A program linked from no module (a file's) has no origins to keep.
  defp origins(nil, _sources), do: nil

  # The helpers below are the passes' own (`@doc false`).

  # Rewrites a program a statement at a time: `fun` is given each
  # statement that is not a component, with its id, and answers the
  # statements that take its place. A component keeps its place and its
  # members are rewritten inside it. Answers the program and its sources.
  @doc false
  @spec rewrite(IR.Program.t(), (IR.statement(), IR.id() -> [IR.statement()])) ::
          {IR.Program.t(), sources()}
  def rewrite(%IR.Program{statements: statements}, fun) when is_function(fun, 2) do
    {statements, sources} =
      statements
      |> Enum.with_index()
      |> Enum.flat_map(fn
        {%IR.Component{body: body} = component, index} ->
          members =
            body
            |> Enum.with_index()
            |> Enum.flat_map(fn {member, at} -> fun.(member, [index, at]) end)

          [{%{component | body: members}, index}]

        {statement, index} ->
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
