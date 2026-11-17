defmodule Herbrand.Elaborated do
  @moduledoc """
  A program the checker accepts, elaborated: what
  `Herbrand.Check.check/2` answers, and the only program the readers
  after the checker take (`Herbrand.Pass.lower/3`,
  `Herbrand.FlowLog.prepare/2`, `Herbrand.Reference.solve/3`).

  Checking is where a program's meaning is settled, and some of it is
  settled by the types the checker finds. The elaborated program has
  that written into it, so that no reader after the checker has to
  find it again, and none can be given a program nothing checked:

    * every rewrite that follows from a type is made: `-w` of a float
      is `0.0 - w`, where the rule as written says `0 - w`
      (`Herbrand.Elaborate`);
    * every variable and every value of every rule has a type, which
      `Herbrand.Typing` reads off the rule and the declarations.

  Its fields:

    * `program` — the elaborated program;
    * `entry`, `origins`, `modules` — as the linked program it was
      checked from says them (`Herbrand.Link.Linked`): where each
      statement was written, and the rule modules it was linked from;
    * `warnings` — what the checker found that is no error;
    * `declared` — the program's declarations with its components
      instantiated, as the checker read them (`declared/1`).

  A program lowered (`Herbrand.Lowered`) is elaborated too: a pass is
  given an elaborated program and leaves one.
  """

  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Link.Linked
  alias Herbrand.Link.Origins
  alias Herbrand.Program

  @enforce_keys [:program]
  defstruct [:program, entry: nil, origins: nil, modules: %{}, warnings: [], declared: nil]

  @typedoc """
  A program's declarations with its components instantiated: every
  relation and type under the name it has in the flat program, and the
  directives with their references resolved
  (`Herbrand.Program.instantiate/2`, less the rules and facts, which an
  elaboration may rewrite).
  """
  @type declared :: %{
          relations: [Program.declared()],
          types: [{IR.TypeDecl.t(), Program.origin()}],
          inputs: [{IR.Input.t(), Program.origin()}],
          outputs: [{IR.Output.t(), Program.origin()}],
          limits: [{IR.Limit.t(), Program.origin()}]
        }

  @type t :: %__MODULE__{
          program: IR.Program.t(),
          entry: module() | nil,
          origins: Origins.t() | nil,
          modules: %{module() => binary()},
          warnings: [Diagnostic.t()],
          declared: declared() | nil
        }

  @declared [:relations, :types, :inputs, :outputs, :limits]

  @doc """
  The program's declarations with its components instantiated
  (`t:declared/0`): what a reader after the checker names an input, an
  output or a limited relation by. The checker instantiates a program
  to check it and keeps this of what it found, so a checked program is
  not instantiated again for it. One taken unchecked is instantiated
  here.
  """
  @spec declared(t()) :: declared()
  def declared(%__MODULE__{declared: nil, program: program}),
    do: program |> Program.instantiate() |> Map.take(@declared)

  def declared(%__MODULE__{declared: declared}), do: declared

  @doc false
  @spec put_declared(t(), Program.instantiated()) :: t()
  def put_declared(%__MODULE__{} = elaborated, flat),
    do: %{elaborated | declared: Map.take(flat, @declared)}

  @doc """
  A program taken as elaborated without a check, as it is written.

  For a program something else vouches for: one a pass made, which the
  checker need not accept (a lowered program declares relations under
  names the checker keeps for the passes), and a test of what a reader
  does with a program the checker refuses. Nothing is rewritten, so a
  reader of it meets whatever the checker would have refused or made
  explicit. A host has no use for it: `Herbrand.Check.check/2` is how
  a program becomes one of these.
  """
  @spec unchecked(IR.Program.t() | Linked.t()) :: t()
  def unchecked(%IR.Program{} = program), do: %__MODULE__{program: program}

  def unchecked(%Linked{program: program, entry: entry, origins: origins, modules: modules}),
    do: %__MODULE__{program: program, entry: entry, origins: origins, modules: modules}

  @doc """
  Raises for a program that is not elaborated, given to `reader`: the
  readers after the checker take what `Herbrand.Check.check/2` answers
  and nothing else, and none checks a program for its caller.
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
            "#{what}: check it first, `{:ok, elaborated} = Herbrand.Check.check(program)`, " <>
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
