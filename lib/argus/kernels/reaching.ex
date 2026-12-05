defmodule Argus.Kernels.Reaching do
  @moduledoc false

  # The reaching-definitions kernel: for every register an instruction of
  # a function reads, the instructions whose write may be the value read
  # and the parameters that may be, as rows of `Argus.Relations.Reaching`.
  #
  # The solver is `Argus.Instr.Reaching`'s, which host code asks directly
  # (`Argus.Instr.Reaching.sources/3`) and keeps solved for the module it
  # is reading. It is host code because as rules it costs several times
  # the time and memory to give the same rows; those rules are in the test
  # suite (`Argus.Test.Twin.DefUse`) and this kernel is held to them.

  @behaviour Argus.Kernel

  alias Argus.InstrId
  alias Argus.Transcript

  @impl Argus.Kernel
  def grain, do: :function

  @impl Argus.Kernel
  def relations, do: Argus.Relations.Reaching

  @impl Argus.Kernel
  def requires, do: []

  @impl Argus.Kernel
  def tables, do: []

  @doc """
  The reaching definitions of a function: a `reaches` row for each write
  that may be what a read reads, a `reaches_param` row for each
  parameter that may be.
  """
  @impl Argus.Kernel
  @spec run(Transcript.Function.t(), map(), Argus.Kernel.rows()) :: Argus.Kernel.rows()
  def run(%Transcript.Function{} = function, _required \\ %{}, _tables \\ %{}) do
    {reaches, params} =
      function.module
      |> Argus.Instr.Reaching.uses([Transcript.Function.to_disassembled(function)])
      |> Enum.reduce({[], []}, fn {source, register, use}, {reaches, params} ->
        {kind, n} = register(register)

        case source do
          {:param, k} -> {reaches, [{InstrId.format(use), n, k} | params]}
          write -> {[{InstrId.format(use), kind, n, InstrId.format(write)} | reaches], params}
        end
      end)

    %{reaches: Enum.sort(reaches), reaches_param: Enum.sort(params)}
  end

  # A register as the solver spells it (`"x0"`, `"fr1"`), taken apart.
  defp register("fr" <> n), do: {"fr", String.to_integer(n)}
  defp register(<<kind::binary-size(1), n::binary>>), do: {kind, String.to_integer(n)}
end
