defmodule Argus.Kernel do
  @moduledoc false

  # A closed analysis over one function or one module that rules cannot or
  # should not express.
  #
  # A kernel is a pure function of its inputs: the transcript, the outputs
  # of the kernels it requires for the same function or module, and the
  # rows of the model tables it names. It reads no process dictionary it
  # did not write, no code path, no application environment and no clock.
  # Its outputs are rows of the relations its `relations/0` module
  # declares.
  #
  # Dominance and reaching definitions are the first two: as rules they
  # give the same rows as the host code and cost many times its time and
  # memory, so the host computes them and the rules are kept as their
  # specification, in the test suite.

  @typedoc "What one run covers."
  @type grain :: :function | :module

  @typedoc "The transcript of what one run covers: the value its rows are written from."
  @type transcript :: Argus.Transcript.Function.t() | Argus.Transcript.t()

  @typedoc """
  Typed rows by relation: integers and strings, in the column order the
  relation is declared with.
  """
  @type rows :: %{optional(atom()) => [tuple()]}

  @doc "Whether a run covers one function or one module."
  @callback grain() :: grain()

  @doc """
  The rule module that declares this kernel's output relations: inputs
  (`input name(...)`), each with its `@doc`. Nothing else declares them,
  and no rule derives them.
  """
  @callback relations() :: module()

  @doc "The kernels whose results for the same function or module this one reads."
  @callback requires() :: [module()]

  @doc "The model relations (facts of rule modules) this kernel reads, by name."
  @callback tables() :: [atom()]

  @doc """
  Runs the kernel. `required` holds each required kernel's result, as
  that kernel returned it.
  """
  @callback run(transcript(), required :: %{optional(module()) => rows()}, tables :: rows()) ::
              rows()

  @doc """
  Optional: false for a function that can have no rows, decided from its
  name and arity alone.
  """
  @callback candidate?({atom(), arity()}) :: boolean()

  @optional_callbacks candidate?: 1
end
