defmodule Herbrand.Lowered do
  @moduledoc """
  A program lowered for an engine (`Herbrand.Pass.lower/3`): the
  program the engine is given, and everything that reads a solve of it
  back as the written program's, from one run of the passes.

    * `program` — the lowered program;
    * `origins` — where each of its statements was written, for a
      program linked from rule modules (`Herbrand.Link.Origins`), and
      `nil` for any other;
    * `sources` — for each of its statements, the index of the
      statement of the written program it was made from;
    * `boundary` — how the written program's values cross to the
      lowered program's ids and back (`Herbrand.Values.Boundary`), or
      `nil` where lowering leaves the program's values to the engine:
      for an engine that holds them, and for a program with no union or
      list type;
    * `stops` — what a limit of the lowered program is of the program
      as written, by the limited relation's name (`stop/2`).

  ## Stability

  Documented, not promised: what lowering makes follows the language
  and the engine (`Herbrand.Pass`, "Stability").
  """

  alias Herbrand.Elaborated
  alias Herbrand.IR
  alias Herbrand.Link.Linked
  alias Herbrand.Link.Origins
  alias Herbrand.Pass
  alias Herbrand.Values.Boundary

  @enforce_keys [:program, :origins, :sources, :boundary, :stops]
  defstruct [:program, :origins, :sources, :boundary, :stops]

  @typedoc """
  What a limit reached is of the program as written: the limit of a
  relation it limits, by the name it declares the relation with, or the
  bound of a type whose values the limited relation counts.
  """
  @type stop :: {:limit, String.t()} | {:bound, String.t()}

  @type t :: %__MODULE__{
          program: IR.Program.t(),
          origins: Origins.t() | nil,
          sources: Pass.sources(),
          boundary: Boundary.t() | nil,
          stops: %{String.t() => stop()}
        }

  @doc """
  What a limit reached in the lowered program is of the program as
  written: `relation` is the relation an engine names as it stops. A
  relation the lowered program does not limit is answered as its own
  limit.
  """
  @spec stop(t(), String.t()) :: stop()
  def stop(%__MODULE__{stops: stops}, relation) when is_binary(relation),
    do: Map.get(stops, key(relation), {:limit, relation})

  @doc """
  The linked program lowered: `linked` as the program it was lowered
  to, each statement with the origin of the statement it was made from,
  which is what `Herbrand.FlowLog.Emit.files/2` writes as its modules'
  files.
  """
  @spec linked(t(), Linked.t()) :: Linked.t()
  def linked(%__MODULE__{program: program, origins: origins}, %Linked{} = linked),
    do: %{linked | program: program, origins: origins}

  @doc """
  The lowered program as the elaborated program it is: what
  `Herbrand.Reference.solve/3` solves in an engine's place, and what
  `Herbrand.Pass.lower/3` lowers further.
  """
  @spec elaborated(t()) :: Elaborated.t()
  def elaborated(%__MODULE__{program: program, origins: origins}),
    do: %Elaborated{program: program, origins: origins}

  @doc false
  @spec key(String.t()) :: String.t()
  def key(relation), do: relation |> Pass.flat_name() |> Herbrand.Name.key()
end
