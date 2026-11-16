defmodule Argus.Test.Watch do
  @moduledoc """
  The file calls a function makes, watched: for a test that holds a run
  to the directories it was told to keep to.

  Every process of the VM is traced, so this is for a VM of the test's
  own (`Argus.Test.Peer`), where no other test's calls are seen.
  """

  @doc """
  Runs `fun` with every call into `:prim_file` (which every file
  operation of the VM goes through) and every port opened, in every
  process, traced: `{result, calls, seen}`, `calls` those whose
  arguments name a path under `root` and `seen` how many were watched.

  An engine argus starts is another OS process and is not watched; it
  reads and writes the paths argus hands it, which are.
  """
  @spec under(Path.t(), (-> result)) ::
          {result, [{module(), atom(), [term()]}], non_neg_integer()}
        when result: var
  def under(root, fun) when is_binary(root) and is_function(fun, 0) do
    parent = self()
    collector = spawn_link(fn -> collect(root, [], 0, parent) end)
    :erlang.trace_pattern({:prim_file, :_, :_}, true, [:local])
    :erlang.trace_pattern({:erlang, :open_port, 2}, true, [:global])
    :erlang.trace(:all, true, [:call, {:tracer, collector}])

    try do
      result = fun.()
      :erlang.trace(:all, false, [:call])
      # Every trace message sent before this is delivered before its answer.
      ref = :erlang.trace_delivered(:all)

      receive do
        {:trace_delivered, :all, ^ref} -> :ok
      end

      send(collector, {:done, parent})

      receive do
        {:watched, calls, seen} -> {result, calls, seen}
      end
    after
      :erlang.trace(:all, false, [:call])
      :erlang.trace_pattern({:prim_file, :_, :_}, false, [:local])
      :erlang.trace_pattern({:erlang, :open_port, 2}, false, [:global])
    end
  end

  defp collect(root, calls, seen, parent) do
    receive do
      {:trace, _pid, :call, {module, function, arguments}} ->
        calls =
          if names?(arguments, root), do: [{module, function, arguments} | calls], else: calls

        collect(root, calls, seen + 1, parent)

      {:done, ^parent} ->
        send(parent, {:watched, Enum.reverse(calls), seen})
    end
  end

  @doc """
  Whether a path under `root` is anywhere in a term: as a binary or a
  charlist, alone or inside a tuple, a list or a map (a port's `args:`,
  its `cd:`).
  """
  @spec names?(term(), Path.t()) :: boolean()
  def names?(term, root) when is_binary(term), do: String.contains?(term, root)

  def names?(term, root) when is_list(term) do
    if term != [] and :io_lib.printable_unicode_list(term),
      do: term |> List.to_string() |> String.contains?(root),
      else: any?(term, root)
  end

  def names?(term, root) when is_tuple(term), do: term |> Tuple.to_list() |> names?(root)
  def names?(term, root) when is_map(term), do: term |> Map.to_list() |> names?(root)
  def names?(_term, _root), do: false

  defp any?([head | tail], root), do: names?(head, root) or any?(tail, root)
  defp any?([], _root), do: false
  defp any?(tail, root), do: names?(tail, root)
end
