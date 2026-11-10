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

  @pins Path.expand("../herbrand/plan_pins.exs", __DIR__)

  @doc "The file of plan pins."
  @spec pins_file() :: Path.t()
  def pins_file, do: @pins

  @doc """
  The pinned digest of each program's plan (`digest/1`), by the
  program's path under the rules' root.
  """
  @spec pins() :: %{String.t() => String.t()}
  def pins, do: @pins |> Code.eval_file() |> elem(0)

  @doc """
  A plan as one digest: the SHA-256, in hex, of the decoded plan written
  again as JSON with every object's keys in order and no space. Two
  plans have one digest exactly when they are equal as values, whatever
  order the engine wrote their keys in.
  """
  @spec digest(term()) :: String.t()
  def digest(plan) do
    :sha256 |> :crypto.hash(canonical(plan)) |> Base.encode16(case: :lower)
  end

  defp canonical(map) when is_map(map) do
    members =
      map
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map_intersperse(",", fn {key, value} when is_binary(key) ->
        [:json.encode(key), ":", canonical(value)]
      end)

    ["{", members, "}"]
  end

  defp canonical(list) when is_list(list),
    do: ["[", Enum.map_intersperse(list, ",", &canonical/1), "]"]

  defp canonical(scalar), do: :json.encode(scalar)

  @doc """
  The digest of the plan of each program under `root`, by the program's
  path under it: `programs` planned at once, each plan kept under `dir`.
  """
  @spec digests(Path.t(), Path.t(), [String.t()], Path.t()) :: %{String.t() => String.t()}
  def digests(tool, root, programs, dir) do
    File.mkdir_p!(dir)

    programs
    |> Task.async_stream(
      fn relative ->
        cache = Path.join(dir, String.replace(relative, "/", "-") <> ".plan")
        {relative, digest(plan(tool, Path.join(root, relative), cache))}
      end,
      timeout: 120_000
    )
    |> Map.new(fn {:ok, pair} -> pair end)
  end

  @doc "The pins file's text for a map of digests."
  @spec render(%{String.t() => String.t()}) :: String.t()
  def render(digests) do
    body =
      digests
      |> Enum.sort()
      |> Enum.map_join(",\n", fn {program, digest} ->
        "#{inspect(program)} => #{inspect(digest)}"
      end)

    text = """
    # FlowLog's plan of each program argus ships, as a digest
    # (`Herbrand.Test.Plan.digest/1`). A plan is the dataflow a program
    # runs as, whatever its text: a change here is a change in what a
    # program computes, or a FlowLog that plans differently. Recorded by
    # `HERBRAND_RECORD_PLANS=1 mix test test/herbrand/plan_pins_test.exs`;
    # do not edit.
    %{
    #{body}
    }
    """

    # As `mix format` leaves it, so that a recorded file is a clean one.
    IO.iodata_to_binary([Code.format_string!(text), "\n"])
  end
end
