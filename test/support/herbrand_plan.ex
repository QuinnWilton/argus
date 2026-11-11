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

  @pins Path.expand("../argus/herbrand/plan_pins.exs", __DIR__)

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
  again as JSON with every object's keys in order and no space, its
  inputs and outputs in a fixed order (`ordered/1`). Two plans have one
  digest exactly when they are equal as values up to the order the
  program declares its inputs and outputs in, whatever order the engine
  wrote their keys in.
  """
  @spec digest(term()) :: String.t()
  def digest(plan) do
    :sha256 |> :crypto.hash(canonical(ordered(plan))) |> Base.encode16(case: :lower)
  end

  @doc """
  A plan with its inputs and outputs in an order of their own, not the
  one the program declares them in: the plan's by their relations'
  fingerprints, the host's by name, and the two lists of positions that
  tie a host relation to the plan's rewritten to say the same thing.

  FlowLog lists a program's inputs and outputs in the order they are
  declared, and the engine keeps them so, but no row depends on it.
  What it keeps (`Prepared` in `native/flowlog/tool/src/generic.rs`) is
  the host's inputs and outputs, the plan's, and `input_index` and
  `output_order`, each host relation's position among the plan's. Those
  two are the only positions into the lists: a step of the plan names a
  collection by its fingerprint, and the host names an input by its
  name. So a program whose declarations were moved about has the plan
  it had, in another order, and this is the same value for both.

  Anything that is not such a plan is left as it is. One that is, and
  whose positions do not fit its lists, raises: it is not a plan this
  knows how to read.
  """
  @spec ordered(term()) :: term()
  def ordered(
        %{
          "inputs" => inputs,
          "outputs" => outputs,
          "input_index" => input_index,
          "output_order" => output_order,
          "plan" => %{"inputs" => planned_inputs, "outputs" => planned_outputs} = plan
        } = prepared
      ) do
    {planned_inputs, inputs, input_index} = reorder(planned_inputs, inputs, input_index)
    {planned_outputs, outputs, output_order} = reorder(planned_outputs, outputs, output_order)

    %{
      prepared
      | "inputs" => inputs,
        "outputs" => outputs,
        "input_index" => input_index,
        "output_order" => output_order,
        "plan" => %{plan | "inputs" => planned_inputs, "outputs" => planned_outputs}
    }
  end

  def ordered(other), do: other

  # The plan's relations by fingerprint and the host's by name, with
  # each host relation's position among the plan's as they now stand.
  defp reorder(planned, hosted, positions)
       when is_list(planned) and is_list(hosted) and length(hosted) == length(positions) do
    indexed = Enum.with_index(planned)
    sorted = Enum.sort_by(indexed, fn {%{"relation" => fingerprint}, _was} -> fingerprint end)
    now = for {{_relation, was}, at} <- Enum.with_index(sorted), into: %{}, do: {was, at}

    if length(Enum.uniq_by(planned, & &1["relation"])) != length(planned) do
      raise ArgumentError, "a plan lists one relation twice"
    end

    {hosted, positions} =
      hosted
      |> Enum.zip(Enum.map(positions, &Map.fetch!(now, &1)))
      |> Enum.sort_by(fn {%{"name" => name}, _at} -> name end)
      |> Enum.unzip()

    {Enum.map(sorted, &elem(&1, 0)), hosted, positions}
  end

  @doc """
  A plan's shape: the plan with nothing in it that depends on how its
  relations are spelled or on the order FlowLog lists things in, to
  hold two programs to one dataflow when one renames the other's
  relations.

  FlowLog names a collection by a fingerprint: of a relation's name,
  or of the step that computes it, names and all. Here a relation is
  named by its name as `rename` gives it, and a computed collection by
  a digest of the step that computes it, read the same way, down to
  the relations it starts from. Steps, heads, strata, inputs, outputs
  and limits are each put in an order of their own: a plan lists every
  step after the steps it reads, and any such order is one dataflow.

  Two plans of one shape compute the same rows for every input, each
  relation of one under the name `rename` gives it in the other.
  """
  @spec shape(term(), (String.t() -> String.t())) :: term()
  def shape(%{"inputs" => inputs, "outputs" => outputs, "plan" => plan}, rename) do
    labels =
      Map.new(plan["labels"], fn {fingerprint, label} ->
        {String.to_integer(fingerprint), label}
      end)

    # `:json` reads a stratum with no loop as `:null`.
    recursion = fn stratum -> with :null <- stratum["recursion"], do: nil end

    steps =
      for stratum <- plan["strata"],
          step <- stratum["prelude"] ++ ((recursion.(stratum) || %{})["body"] || []),
          [{_kind, %{"output" => output} = fields}] = Map.to_list(step),
          into: %{},
          do: {output, fields}

    name = &collection(&1, steps, labels, rename)

    # FlowLog writes an instance's relation with a dot where it reports
    # it, and with a middle dot where it plans with it.
    reported = &(&1 |> rename.() |> String.replace("·", "."))

    hosted = fn listed ->
      listed |> Enum.map(&%{&1 | "name" => reported.(&1["name"])}) |> Enum.sort()
    end

    %{
      hosted_inputs: hosted.(inputs),
      hosted_outputs: hosted.(outputs),
      inputs:
        plan["inputs"] |> Enum.map(&%{&1 | "relation" => name.(&1["relation"])}) |> Enum.sort(),
      outputs: plan["outputs"] |> Enum.map(&name.(&1["relation"])) |> Enum.sort(),
      limits:
        plan["limits"]
        |> Enum.map(&%{&1 | "relation" => name.(&1["relation"]), "name" => reported.(&1["name"])})
        |> Enum.sort(),
      strata:
        plan["strata"]
        |> Enum.map(fn stratum ->
          recursion = recursion.(stratum)

          %{
            steps: stratum["prelude"] |> Enum.map(&step_shape(&1, name)) |> Enum.sort(),
            heads:
              stratum["heads"]
              |> Enum.map(fn head ->
                %{
                  head
                  | "relation" => name.(head["relation"]),
                    "parts" => head["parts"] |> Enum.map(name) |> Enum.sort()
                }
              end)
              |> Enum.sort(),
            recursion:
              recursion &&
                %{
                  enter: recursion["enter"] |> Enum.map(name) |> Enum.sort(),
                  feedback: recursion["feedback"] |> Enum.map(name) |> Enum.sort(),
                  leave: recursion["leave"] |> Enum.map(name) |> Enum.sort(),
                  steps: recursion["body"] |> Enum.map(&step_shape(&1, name)) |> Enum.sort()
                }
          }
        end)
        |> Enum.sort()
    }
  end

  # A collection's name: a computed one by the step that computes it, a
  # relation by its own.
  defp collection(fingerprint, steps, labels, rename) do
    case steps do
      %{^fingerprint => fields} ->
        read = &collection(&1, steps, labels, rename)
        {:computed, :crypto.hash(:sha256, :erlang.term_to_binary(fields_shape(fields, read)))}

      _relation ->
        {:relation, rename.(Map.fetch!(labels, fingerprint))}
    end
  end

  defp step_shape(step, name) do
    [{kind, fields}] = Map.to_list(step)
    {kind, name.(fields["output"]), fields_shape(fields, name)}
  end

  # A step's fields with the collections it reads named, and without
  # the fingerprint it is itself known by.
  defp fields_shape(fields, name) do
    fields
    |> Map.delete("output")
    |> Map.new(fn
      {key, fingerprint} when key in ["input", "left", "right", "matches"] ->
        {key, name.(fingerprint)}

      {"groups", %{"Of" => fingerprint}} ->
        {"groups", {:of, name.(fingerprint)}}

      other ->
        other
    end)
    |> Enum.sort()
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
    # `HERBRAND_RECORD_PLANS=1 mix test test/argus/herbrand/plan_pins_test.exs`;
    # do not edit.
    %{
    #{body}
    }
    """

    # As `mix format` leaves it, so that a recorded file is a clean one.
    IO.iodata_to_binary([Code.format_string!(text), "\n"])
  end
end
