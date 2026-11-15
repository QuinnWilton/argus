defmodule Herbrand.Test.Plan do
  @moduledoc """
  FlowLog's plan of a program, for tests that hold two spellings of one
  program to the same dataflow.
  """

  import ExUnit.Assertions

  @doc """
  The plan of the program at `path` (`Argus.Changes.plan/3`), decoded;
  a program the engine does not plan fails the test.
  """
  @spec plan(Path.t(), Path.t(), Path.t()) :: term()
  def plan(tool, path, cache) do
    assert {:ok, plan} = Argus.Changes.plan(tool, path, cache)
    plan
  end

  @doc "The top-level keys on which two plans differ."
  @spec differing_keys(term(), term()) :: [term()]
  def differing_keys(one, other) when is_map(one) and is_map(other) do
    for key <- Enum.uniq(Map.keys(one) ++ Map.keys(other)), one[key] != other[key], do: key
  end

  def differing_keys(_one, _other), do: [:whole_plan]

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
        {relative, Argus.Changes.digest(plan(tool, Path.join(root, relative), cache))}
      end,
      timeout: 120_000
    )
    |> Map.new(fn {:ok, pair} -> pair end)
  end
end
