defmodule Herbrand.Elaborated do
  @moduledoc """
  A program the checker accepts, elaborated: what
  `Herbrand.check/2` answers, and the only program the readers
  after the checker read (`Herbrand.Pass.lower/2`,
  `Herbrand.Reference.solve/3`, and `Herbrand.FlowLog.prepare/1`,
  which checks any other program it is given first).

  Checking is where a program's meaning is settled, and some of it is
  settled by what the checker resolves and the types it finds. The
  elaborated program has that written into it, so that no reader after
  the checker has to find it again, and none can be given a program
  nothing checked:

    * it holds no component and no instance
      (`Herbrand.Program.flat/1`): every relation and type an instance
      declares is declared under its instance's name (`walk.reaches`),
      every rule, fact and directive of an instance is a statement that
      says those names, and each binding of an instance is the rule it
      stands for;
    * every rewrite that follows from a type is made: `-w` of a float
      is `0.0 - w`, where the rule as written says `0 - w`
      (`Herbrand.Elaborate`);
    * every variable and every value of every rule has a type, which
      `Herbrand.Typing` reads off the rule and the declarations.

  Its fields:

    * `program` — the elaborated program;
    * `entry`, `modules` — as the linked program it was checked from
      says them (`Herbrand.Link.Linked`): the rule modules it was
      linked from;
    * `origins` — where each statement was written. What an instance
      declares and derives is at the instance (its `instance` line);
    * `bindings` — the members its instances gave relations
      (`t:binding/0`), each of which the program holds a rule for;
    * `warnings` — what the checker found that is no error.

  A program lowered (`Herbrand.Lowered`) is elaborated too: a pass is
  given an elaborated program and leaves one.
  """

  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Link.Linked
  alias Herbrand.Link.Origins
  alias Herbrand.Program

  import Herbrand.Name, only: [key: 1]

  # How many of a program's relations a refusal lists, where no name is
  # near the one asked for.
  @shown 40

  @enforce_keys [:program]
  defstruct [:program, entry: nil, origins: nil, modules: %{}, warnings: [], bindings: []]

  @typedoc """
  A member an instance gave a relation (`instance walk = Reach, edge:
  calls`), as the two are named in the elaborated program: `walk.edge`
  and `calls`. The program holds the rule the binding stands for,
  `walk.edge(from, to) :- calls(from, to)`.
  """
  @type binding :: {member :: String.t(), relation :: String.t()}

  @type t :: %__MODULE__{
          program: IR.Program.t(),
          entry: module() | nil,
          origins: Origins.t() | nil,
          modules: %{module() => binary()},
          warnings: [Diagnostic.t()],
          bindings: [binding()]
        }

  @doc false
  @spec new(Linked.t(), Program.instantiated()) :: t()
  def new(%Linked{program: program, origins: origins} = linked, flat) do
    {%IR.Program{statements: statements} = program, sources} = Program.Flat.program(program, flat)

    # A program with instances declares what they hold ahead of its
    # rules. Put in the order of what each statement came from, a linked
    # program is its modules' files read in order.
    {program, sources} =
      if origins == nil do
        {program, sources}
      else
        {statements, sources} =
          statements
          |> Enum.zip(sources)
          |> Enum.sort_by(fn {_statement, index} -> index end)
          |> Enum.unzip()

        {%{program | statements: statements}, sources}
      end

    %__MODULE__{
      program: program,
      entry: linked.entry,
      origins: origins && Origins.select(origins, sources),
      modules: linked.modules,
      bindings: for(%{bound: bound, to: to} <- flat.bindings, do: {bound, to})
    }
  end

  @doc """
  A program taken as elaborated without a check, as it is written.

  For a program something else vouches for: one a pass made, which the
  checker need not accept (a lowered program declares relations under
  names the checker keeps for the passes), and a test of what a reader
  does with a program the checker refuses. Its components are
  instantiated, as an elaborated program's are, and nothing else is
  rewritten, so a reader of it meets whatever the checker would have
  refused or made explicit. A host has no use for it:
  `Herbrand.check/2` is how a program becomes one of these.

  Raises `Herbrand.Program.Error` for a program whose components do
  not hold together.
  """
  @spec unchecked(IR.Program.t() | Linked.t()) :: t()
  def unchecked(%IR.Program{} = program), do: unchecked(Linked.new(program))
  def unchecked(%Linked{program: program} = linked), do: new(linked, Program.instantiate(program))

  @typedoc """
  Which relations a solve of a program answers (`answering/2`):

    * `:outputs` — the relations the program declares outputs, which
      is what a solve answers when nothing else is asked;
    * `:all` — every relation an output depends on, the outputs among
      them: what a solve of the program computes on its way to them,
      and so everything that can say why an output holds a row or
      lacks one;
    * a list of names — the outputs and each relation named, by an
      atom or a string, as the program declares it: `:within`,
      `"walk.reaches"` for a relation of the instance `walk`, and a
      relation a module keeps private by its name in the linked
      program (`Herbrand.Link.private_name/2`). Names are matched
      without regard to case, as a rule's are.
  """
  @type relations :: :outputs | :all | [atom() | String.t()]

  @doc """
  The program with each relation asked for declared an output, beside
  the outputs it has: the program a solve answers the relations of
  (`t:relations/0`). It is how the rows of a relation that is no output
  are read while a program is debugged, with no edit of its rules:

      {:ok, elaborated} = Herbrand.check(MyApp.Rules.Reach)
      asked = Herbrand.Elaborated.answering(elaborated, [:frontier])
      Herbrand.solve(asked, inputs)
      #=> {:ok, %{"reaches" => [...], "frontier" => [...]}}

  A caller with a program not yet checked says the same thing where it
  is checked: `relations:` is an option of `Herbrand.check/2`
  (`t:Herbrand.Check.option/0`), and so of `Herbrand.solve/3` and
  `Herbrand.FlowLog.prepare/2`, and the check answers this program,
  having checked it as the program it is. Here nothing is checked
  again: an elaborated program is taken as its check left it.

  A relation asked for is answered as the written program defines it,
  by either engine, since it is an output of the program each is given:

    * a relation of a component's instance is named as the program
      names it, `walk.reaches`;
    * a demanded relation holds the rows of the keys its demand
      relation holds, and no others: that is the relation the program
      defines (`docs/herbrand/semantics.md`, "Demand");
    * a relation with a `min` or `max` column holds one row for each
      value of its other columns, the best, and one with a preference
      the rows of the earliest tier of each group: the rows a reader of
      the relation reads, and not the candidates they were chosen
      among;
    * a member an instance's binding fills (`instance walk = Reach,
      edge: calls`) holds the rows of the relation it is given.

  One kind of relation cannot be asked for. An inline relation is
  never computed: a rule that reads it reads its rules written in its
  place, and it has no rows of its own
  (`docs/herbrand/semantics.md`, "Inline relations"). `:all` leaves
  inline relations out, and naming one raises, saying to drop `inline:
  true` to read what its rules derive.

  Naming a relation no output depends on solves it as an output is
  solved: its rules run, a limit on it or on what it reads may stop the
  solve, and an input it reads must be given. The checker holds a rule
  no output reaches to less than one a solve runs (`Herbrand.Check`,
  "What it finds"), so such a relation's rules may be ones no engine
  solves: the check that is asked for it says so (`relations:`), and
  here the reference engine does, as a `Herbrand.Reference.Error`.
  `:all` adds nothing to what a solve computes, and none of this
  touches it.

  `:all` answers the inputs an output depends on too, with the rows
  they were given and any a rule adds to them (`derives_input: true`).

  The program answered is another program than the one given, with
  more outputs: on the reference engine that costs nothing, and for
  FlowLog it is another text and so another engine, and a relation
  asked for must be one an engine's file holds
  (`Herbrand.FlowLog.prepare/2`, "Relations asked for").

  Raises `ArgumentError` for a name that is no relation of the program,
  with the nearest names it has, for an inline relation, and for
  anything that is not `:outputs`, `:all` or a list of names.
  """
  @spec answering(t(), relations()) :: t()
  def answering(%__MODULE__{} = elaborated, :outputs), do: elaborated

  def answering(%__MODULE__{program: %IR.Program{statements: statements}} = elaborated, asked)
      when asked == :all or is_list(asked) do
    declared = for %IR.Relation{} = relation <- statements, do: relation
    outputs = for %IR.Output{relation: name} <- statements, into: %{}, do: {key(name), true}

    asked =
      case asked do
        :all -> reached(statements, declared, Map.keys(outputs))
        names -> named!(names, declared)
      end

    more = for %IR.Relation{name: name} <- asked, not is_map_key(outputs, key(name)), do: name
    answering(elaborated, statements, Enum.uniq_by(more, &key/1))
  end

  def answering(%__MODULE__{}, other) do
    raise ArgumentError,
          "`relations:` takes `:outputs`, `:all` or a list of relations' names, not " <>
            inspect(other)
  end

  defp answering(elaborated, _statements, []), do: elaborated

  defp answering(%__MODULE__{origins: origins} = elaborated, statements, names) do
    # An output added is written where its relation is declared, as an
    # input the linker adds is: a reader that asks where it came from
    # is told the declaration.
    origins =
      if origins do
        declared =
          for {%IR.Relation{name: name}, index} <- Enum.with_index(statements),
              into: %{},
              do: {key(name), elem(origins.statements, index)}

        places = Enum.map(names, &Map.fetch!(declared, key(&1)))
        %{origins | statements: List.to_tuple(Tuple.to_list(origins.statements) ++ places)}
      end

    added = for name <- names, do: %IR.Output{relation: name}
    %{elaborated | program: %IR.Program{statements: statements ++ added}, origins: origins}
  end

  # Every relation the outputs depend on that has rows of its own, in
  # the order the program declares them. A reader of an inline relation
  # depends on what the inline relation's rules read, and a demanded
  # relation on the relation of its keys.
  defp reached(statements, declared, outputs) do
    reads =
      Enum.reduce(statements, %{}, fn
        %IR.Rule{heads: heads, body: body}, reads ->
          read =
            for {_how, name} <- IR.head_references(heads) ++ IR.body_references(body),
                do: key(name)

          Enum.reduce(heads, reads, fn %IR.Atom{relation: head}, reads ->
            Map.update(reads, key(head), read, &(read ++ &1))
          end)

        %IR.Relation{name: name, demand: {demand, _columns}}, reads ->
          Map.update(reads, key(name), [key(demand)], &[key(demand) | &1])

        _other, reads ->
          reads
      end)

    reached = Herbrand.Graph.reachable(outputs, reads)

    for %IR.Relation{name: name, inline: false} = relation <- declared,
        reached[key(name)],
        do: relation
  end

  defp named!(names, declared) do
    by_key = Map.new(declared, &{key(&1.name), &1})

    for name <- names do
      if not (is_binary(name) or (is_atom(name) and name not in [nil, true, false])) do
        raise ArgumentError,
              "`relations:` names each relation by an atom or a string, and holds " <>
                inspect(name)
      end

      name = to_string(name)

      case by_key do
        %{^name => relation} -> askable!(relation)
        _other -> askable!(Map.get(by_key, key(name)) || unknown!(name, declared))
      end
    end
  end

  defp askable!(%IR.Relation{inline: false} = relation), do: relation

  defp askable!(%IR.Relation{name: name, inline: true}) do
    raise ArgumentError,
          "`#{name}` is an inline relation, and has no rows to answer: it is never computed, " <>
            "and a rule that reads it reads its rules written in its place. Ask for the " <>
            "relations its readers derive, or drop `inline: true` from its declaration to " <>
            "read what its rules derive"
  end

  @spec unknown!(String.t(), [IR.Relation.t()]) :: no_return()
  defp unknown!(name, declared) do
    names = Enum.map(declared, & &1.name)

    # A relation of an instance or a private one is often asked for by
    # its last part alone.
    dotted = for declared <- names, key(Herbrand.Name.local(declared)) == key(name), do: declared

    hint =
      cond do
        dotted != [] ->
          "it is named in full: " <> Enum.map_join(dotted, ", ", &"`#{&1}`")

        suggestion = Herbrand.Check.Types.nearest(name, names) ->
          suggestion

        names == [] ->
          "it declares none"

        true ->
          {shown, more} = names |> Enum.sort() |> Enum.split(@shown)
          rest = if more == [], do: "", else: ", and others"
          "its relations are " <> Enum.map_join(shown, ", ", &"`#{&1}`") <> rest
      end

    raise ArgumentError,
          "`relations:` names `#{name}`, which is no relation of the program: #{hint}"
  end

  @doc """
  Raises for a program that is not elaborated, given to `reader`: a
  reader after the checker that takes what `Herbrand.check/2` answers
  and nothing else, and checks no program for its caller.
  """
  @spec required!(term(), String.t()) :: no_return()
  def required!(given, reader) do
    what =
      case given do
        %IR.Program{} -> "a program nothing has checked (a `Herbrand.IR.Program`)"
        %Linked{} -> "a linked program nothing has checked (a `Herbrand.Link.Linked`)"
        other -> inspect(other, limit: 3)
      end

    raise ArgumentError,
          "`#{reader}` takes an elaborated program (`Herbrand.Elaborated`) and is given " <>
            "#{what}: check it first, `{:ok, elaborated} = Herbrand.check(program)`, " <>
            "or take it as it is with `Herbrand.Elaborated.unchecked/1`"
  end

  @doc """
  The elaborated program as a linked one: what
  `Herbrand.FlowLog.Emit.files/2` writes as its modules' files.
  """
  @spec linked(t()) :: Linked.t()
  def linked(%__MODULE__{program: program, entry: entry, origins: origins, modules: modules}),
    do: %Linked{program: program, entry: entry, origins: origins, modules: modules}
end
