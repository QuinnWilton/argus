defmodule Argus.Extractors.CallVerdicts do
  @moduledoc false

  # The verdicts about a call's arguments that the rules of the arguments stage take
  # from host code, because the argument facts
  # (`Argus.Extractors.Arguments`) cannot say them.
  #
  # Each is the answer to one question about one kind of call, so unlike
  # the argument facts they are not neutral: each names the calls it is
  # asked of, through the same tables the rules read (`Argus.Apis`).
  #
  # ## Emitted facts
  #
  # - `command_static(id, func)`: the `System.cmd/2,3` call at `id` runs a
  #   program its arguments cannot turn into code, as far as its own
  #   function shows (`Argus.Extractor.Commands.fixed_command?/3`). The
  #   walk that decides it reads what a list holds on every path, a
  #   program's name and a task's spelling.
  # - `node_list_arg(id, pos, nodes)`: which nodes the node list at
  #   argument `pos` of a `:global` operation names
  #   (`Argus.Extractor.Resolve.node_list/3`). The walk reads cons cells
  #   whose heads are calls' results (`[node() | Node.list()]`) and keeps
  #   an answer when the paths agree on the verdict, not on the value; the
  #   argument facts hold a list's elements only where they are terms.

  @behaviour Argus.Extractor

  alias Argus.Apis
  alias Argus.Extractor.Argv
  alias Argus.Extractor.Commands
  alias Argus.Extractor.Helpers
  alias Argus.Extractor.Resolve
  alias Argus.InstrId

  import Argus.Extractor.Facts, only: [add_fact: 3]

  @impl true
  def relations, do: [:command_static, :node_list_arg]

  @impl true
  @doc false
  def candidate_instructions?(instructions) do
    Enum.any?(instructions, fn instruction ->
      case Helpers.match_remote_call(instruction) do
        {:ok, m, f, a} ->
          Apis.command_call?({m, f, a}) or Apis.node_list_position({m, f, a}) != nil

        :none ->
          false
      end
    end)
  end

  @impl true
  @spec extract(Argus.Extractor.module_data()) :: Argus.Facts.raw()
  def extract(module_data) do
    Helpers.each_remote_call(module_data, %{}, fn facts, ctx, mfa ->
      facts
      |> command(ctx, mfa)
      |> node_list(ctx, mfa)
    end)
  end

  defp command(facts, ctx, mfa) do
    with true <- Apis.command_call?(mfa),
         {scope, key} = Argv.function(ctx.instrs),
         true <- Commands.fixed_command?(ctx, scope, key) do
      add_fact(facts, :command_static, [InstrId.mint(ctx.func_id, ctx.idx), ctx.func_id])
    else
      false -> facts
    end
  end

  defp node_list(facts, ctx, mfa) do
    case Apis.node_list_position(mfa) do
      nil ->
        facts

      pos ->
        add_fact(facts, :node_list_arg, [
          InstrId.mint(ctx.func_id, ctx.idx),
          Integer.to_string(pos),
          Resolve.node_list(ctx.instrs, ctx.idx, {:x, pos})
        ])
    end
  end
end
