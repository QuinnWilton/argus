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
