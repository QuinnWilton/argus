defmodule Herbrand.Test.Plan do
  @moduledoc """
  FlowLog's plan of a program, for tests that hold two spellings of one
  program to the same dataflow.
  """

  import ExUnit.Assertions

  @doc """
  The plan of the program at `path`, as the generic engine of the FlowLog
  tool at `tool` keeps it in `cache`: the engine plans as it starts and
  answers once the plan is written, so nothing is solved. The plan is
  decoded, to be compared as a value: the order of its keys differs
  between runs.
  """
  @spec plan(Path.t(), Path.t(), Path.t()) :: term()
  def plan(tool, path, cache) do
    # An engine that finds a plan at `cache` loads it and plans nothing.
    File.rm(cache)
    refute File.exists?(cache)

    port =
      Port.open({:spawn_executable, tool}, [
        :binary,
        :nouse_stdio,
        :exit_status,
        {:packet, 4},
        args: [
          "serve",
          "--program",
          path,
          "--digest",
          "plan",
          "--plan-cache",
          cache,
          "--workers",
          "1"
        ]
      ])

    Port.command(port, :json.encode(%{op: "hello"}))

    receive do
      {^port, {:data, reply}} ->
        Port.close(port)
        assert %{"ok" => true} = :json.decode(reply)
        cache |> File.read!() |> :json.decode()

      {^port, {:exit_status, status}} ->
        flunk("the engine exited with status #{status} planning #{path}")
    after
      60_000 ->
        Port.close(port)
        flunk("the engine did not answer planning #{path}")
    end
  end

  @doc "The top-level keys on which two plans differ."
  @spec differing_keys(term(), term()) :: [term()]
  def differing_keys(one, other) when is_map(one) and is_map(other) do
    for key <- Enum.uniq(Map.keys(one) ++ Map.keys(other)), one[key] != other[key], do: key
  end

  def differing_keys(_one, _other), do: [:whole_plan]
end
