defmodule Argus.FlowLog.DescribeErrorTest do
  @moduledoc """
  `Argus.FlowLog.describe_error/1` knows every reason the code on a
  solve's path answers: a report says why an analysis did not run in
  words, and never as the `inspect/1` of a term.

  The reasons are read from the source: each `{:error, reason}` written
  in the modules a run goes through, by its tag and its size. A reason
  with no clause of its own fails here, unless it is listed below with
  who describes it or why no caller is answered it.
  """

  use ExUnit.Case, async: true

  alias Argus.FlowLog

  # The modules a run goes through from its entry to its engine. The
  # toolchain's and the selection's reasons have describers of their
  # own (`Argus.FlowLog.Toolchain.describe/1`,
  # `Argus.FlowLog.Prebuilt.describe/1`, `Argus.Analysis.Selection.error/1`).
  @sources Path.wildcard("lib/argus/graph/**/*.ex") ++
             Path.wildcard("lib/argus/flowlog/*.ex") ++
             ~w(lib/argus/flowlog.ex lib/argus/graph.ex lib/argus/run.ex lib/argus/driver.ex) ++
             ~w(lib/argus/stages.ex lib/argus/changes.ex lib/argus/analysis.ex) ++
             ~w(lib/argus/analysis/catalog.ex lib/argus/analysis/package.ex) ++
             ~w(lib/argus/analysis/extraction.ex)

  @own_describers ~w(lib/argus/flowlog/toolchain.ex lib/argus/flowlog/prebuilt.ex)

  # Reasons written in those modules that no caller of a run is
  # answered, each with why.
  @not_answered %{
    # What `Argus.FlowLog.Values.handed/2` answers `Argus.Graph.Solve`,
    # which answers `:value_ids` and `:value_declared` for them.
    {:ids, 2} => "translated to :value_ids",
    {:declared, 1} => "translated to :value_declared",
    {:collided, 0} => "translated to :value_collision",
    # Matched on, where a file or a process is looked for.
    {:already_started, 1} => "a process found running is used",
    {:already_loaded, 1} => "an application found loaded is used",
    {:none, 0} => "no engine installed is a build, not an error"
  }

  defp shape(tag) when is_atom(tag), do: {tag, 0}
  defp shape({:{}, _meta, [tag | rest]}) when is_atom(tag), do: {tag, length(rest)}
  defp shape({tag, _one}) when is_atom(tag), do: {tag, 1}
  defp shape(_other), do: nil

  defp quoted(file), do: file |> File.read!() |> Code.string_to_quoted!()

  # Each `{:error, reason}` a file writes, by the reason's shape.
  defp answered(file) do
    {_ast, shapes} =
      Macro.prewalk(quoted(file), [], fn
        {:error, reason} = node, shapes -> {node, [shape(reason) | shapes]}
        node, shapes -> {node, shapes}
      end)

    shapes |> Enum.reject(&is_nil/1) |> Enum.uniq()
  end

  # The clauses of `describe_error/1`: each one's argument and body.
  defp clauses do
    {_ast, clauses} =
      Macro.prewalk(quoted("lib/argus/flowlog.ex"), [], fn
        {:def, _, [{:when, _, [{:describe_error, _, [arg]} | _]}, body]} = node, clauses ->
          {node, [{arg, body} | clauses]}

        {:def, _, [{:describe_error, _, [arg]}, body]} = node, clauses ->
          {node, [{arg, body} | clauses]}

        node, clauses ->
          {node, clauses}
      end)

    clauses
  end

  defp described do
    for {arg, _body} <- clauses(), shape = shape(unaliased(arg)), into: MapSet.new(), do: shape
  end

  # `pattern = name` is the pattern.
  defp unaliased({:=, _meta, [pattern, {name, _, context}]})
       when is_atom(name) and is_atom(context),
       do: pattern

  defp unaliased(pattern), do: pattern

  test "every reason a solve's path answers has a clause, or is listed with why not" do
    described = described()

    undescribed =
      for file <- Enum.uniq(@sources) -- @own_describers,
          shape <- answered(file),
          not MapSet.member?(described, shape),
          not is_map_key(@not_answered, shape),
          # A file error's code is described by its text.
          not posix?(shape),
          do: {shape, file}

    assert undescribed == [],
           "no clause of Argus.FlowLog.describe_error/1 for: " <>
             Enum.map_join(Enum.sort(undescribed), "; ", fn {{tag, size}, file} ->
               "#{inspect(tag)} with #{size} field(s), written in #{file}"
             end)
  end

  defp posix?({code, 0}), do: not match?(~c"unknown POSIX error" ++ _, :file.format_error(code))
  defp posix?(_shape), do: false

  test "a reason is described in words, at any depth" do
    missing = %Argus.MissingRelationError{
      relation: "width_of",
      path: "w.facts",
      reason: :unwritten
    }

    reasons = [
      missing,
      {:crashed, "** (RuntimeError) no"},
      {:missing_output, "shape.csv"},
      {:missing_entry, "abc"},
      {:bad_input, ~s|"x" is given in the column `kind` of the input `tagged`|},
      {:rules_not_found, "/nowhere/rules.dl"},
      {:unknown_analysis, :nope},
      {:link_failed, :call, :enoent},
      {:rules_not_written, String, {:unlowered, "no"}},
      {:rules_not_written, String, :enoent},
      {{:custom, "/a/stage.dl"}, missing},
      {:points_to, {:missing_output, "var_points_to.facts"}},
      {:unreadable_given, "/facts/a__b__given.facts", :eisdir},
      {:plan_timeout, "analyses/races.dl"},
      :flowlog_engine_down,
      :enoent
    ]

    for reason <- reasons do
      text = FlowLog.describe_error(reason)
      assert text != inspect(reason), "#{inspect(reason)} is described as itself"
      refute text =~ "%Argus.MissingRelationError{", "#{inspect(reason)} holds an inspected error"
      refute text =~ "{:", "#{inspect(reason)} is described with a term in it: #{text}"
    end
  end

  test "a reason nothing knows is still answered" do
    assert is_binary(FlowLog.describe_error({:no_such_reason, make_ref()}))
  end

  test "a description names only functions that exist" do
    {_ast, texts} =
      Macro.prewalk(Enum.map(clauses(), &elem(&1, 1)), [], fn
        text, texts when is_binary(text) -> {text, [text | texts]}
        node, texts -> {node, texts}
      end)

    named =
      for text <- texts,
          [_, module, function, arity] <-
            Regex.scan(~r/`((?:[A-Z]\w*\.)+)(\w+[?!]?)\/(\d+)/, text),
          uniq: true do
        {Module.concat([String.trim_trailing(module, ".")]), String.to_atom(function),
         String.to_integer(arity)}
      end

    assert named != []

    for {module, function, arity} <- named do
      assert Code.ensure_loaded?(module) and function_exported?(module, function, arity),
             "a description names #{inspect(module)}.#{function}/#{arity}, which is no function"
    end
  end
end
