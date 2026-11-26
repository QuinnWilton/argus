defmodule Herbrand.Check.Project do
  @moduledoc false

  # What the checks of several programs say when read as one project's
  # (`Herbrand.Check.project/1`).

  alias Herbrand.Diagnostic
  alias Herbrand.Diagnostic.Codes
  alias Herbrand.Diagnostic.Span
  alias Herbrand.IR

  # The codes diagnostics are read by.
  @unreached Codes.code(:unreached_relation)
  @underived Codes.code(:underived)

  @doc """
  What each program's check found, read as one project's: `checked`
  holds, for each program, the rule modules it was linked from and its
  diagnostics (`Herbrand.Check.diagnostics/2`), and each program's
  diagnostics come back without the `H0311` warnings that are true of
  that program alone.

  A module several programs include is a library to each: a program
  that reads half of its relations leaves the other half unreached, and
  `Herbrand.Check.diagnostics/2`, which sees one program, warns of
  each. Here a relation is unreached only when every program that was
  linked from its module says so. One that some program reads is that program's, and is
  reported in none.

  A relation a program reads that nothing in it derives (`H0312`) is
  often derived by rules of the project that the program does not
  include. Each such diagnostic comes back with a note naming the rule
  modules, of any program, whose rules or facts derive a relation of
  that name.
  """
  @spec project(%{program => {[module()], [Diagnostic.t()]}}) :: %{program => [Diagnostic.t()]}
        when program: term()
  def project(checked) when is_map(checked) do
    # Every program by the modules it was linked from, and every place a
    # program finds an unreached relation at.
    includers =
      for {program, {modules, _diagnostics}} <- checked, module <- modules, reduce: %{} do
        acc -> Map.update(acc, module, [program], &[program | &1])
      end

    unreached =
      for {program, {_modules, diagnostics}} <- checked,
          %Diagnostic{code: @unreached, span: %Span{}} = diagnostic <- diagnostics,
          into: MapSet.new(),
          do: {program, unreached_at(diagnostic)}

    underived? =
      Enum.any?(checked, fn {_program, {_modules, diagnostics}} ->
        Enum.any?(diagnostics, &match?(%Diagnostic{code: @underived}, &1))
      end)

    derivers = if underived?, do: derivers(Map.keys(includers)), else: %{}

    Map.new(checked, fn {program, {_modules, diagnostics}} ->
      {program,
       diagnostics
       |> Enum.filter(fn
         %Diagnostic{code: @unreached, span: %Span{module: module}} = diagnostic ->
           at = unreached_at(diagnostic)

           includers
           |> Map.get(module, [program])
           |> Enum.all?(&MapSet.member?(unreached, {&1, at}))

         _other ->
           true
       end)
       |> Enum.map(&derived_elsewhere(&1, derivers))}
    end)
  end

  # The rule modules whose rules or facts derive each relation, by the
  # relation's name in lower case, as the modules spell their heads.
  defp derivers(modules) do
    for module <- Enum.sort(modules),
        Herbrand.Rules.rules?(module),
        name <- module.__herbrand__(:ir).statements |> Enum.flat_map(&heads/1) |> Enum.uniq(),
        reduce: %{} do
      acc -> Map.update(acc, Herbrand.Name.key(name), [module], &(&1 ++ [module]))
    end
  end

  defp heads(%IR.Rule{heads: heads}), do: Enum.map(heads, & &1.relation)
  defp heads(%IR.Fact{relation: relation}), do: [relation]
  defp heads(%IR.Component{body: body}), do: Enum.flat_map(body, &heads/1)
  defp heads(_other), do: []

  defp derived_elsewhere(
         %Diagnostic{code: @underived, span: %Span{token: name}} = diagnostic,
         derivers
       )
       when is_binary(name) do
    case Map.get(derivers, Herbrand.Name.key(name), []) do
      [] ->
        diagnostic

      modules ->
        listed = Enum.map_join(modules, ", ", &"`#{inspect(&1)}`")

        note =
          "in this project, #{listed} #{if length(modules) == 1, do: "derives", else: "derive"} " <>
            "a relation of this name"

        %{diagnostic | notes: diagnostic.notes ++ [note]}
    end
  end

  defp derived_elsewhere(diagnostic, _derivers), do: diagnostic

  defp unreached_at(%Diagnostic{span: %Span{file: file, line: line, token: token}}),
    do: {file, line, token}
end
