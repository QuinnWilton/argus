defmodule Herbrand.Check.Structure do
  @moduledoc false

  # A program that does not hold together, as a diagnostic: what
  # `Herbrand.Program` refuses of a program's components and names
  # (`Herbrand.Program.Error`), and what `Herbrand.Link` refuses of the
  # rule modules a program is linked from (`Herbrand.Link.Error`). Each
  # is a diagnostic of the table every other is in
  # (`Herbrand.Diagnostic.Codes`).

  alias Herbrand.Check.Demand
  alias Herbrand.Check.Report
  alias Herbrand.Check.Types
  alias Herbrand.Diagnostic
  alias Herbrand.Diagnostic.Codes
  alias Herbrand.Diagnostic.Span
  alias Herbrand.Link
  alias Herbrand.Program

  @doc "The diagnostic of a program whose names do not resolve."
  @spec diagnostic(Program.Error.t(), map()) :: Diagnostic.t()
  def diagnostic(%Program.Error{kind: kind, name: name, message: message, id: id}, ctx) do
    code = structure_code(kind)
    fault = %{code: code, message: message, at: {[], name}}

    case id do
      nil ->
        %Diagnostic{
          severity: :error,
          code: Codes.code(code),
          message: message,
          help: Codes.fix(code)
        }

      id ->
        Report.diagnostic(:error, fault, %{id: id, via: []}, ctx)
    end
  end

  # A fault of the program's structure by its kind: each is a diagnostic
  # of the same name, but a relation used and never declared, which is
  # the unknown relation it is anywhere.
  defp structure_code(:undeclared_relation), do: :unknown_relation
  defp structure_code(kind), do: kind

  # A link error by its kind. Rule modules that do not hold together as
  # one program are the fault of structure that stopped them.
  defp link_code(%Link.Error{kind: :unresolved, cause: nil}), do: :unresolved_instance
  defp link_code(%Link.Error{kind: :unresolved, cause: cause}), do: structure_code(cause)
  defp link_code(%Link.Error{kind: :stale}), do: :stale_build
  defp link_code(%Link.Error{kind: kind}), do: kind

  @doc """
  The diagnostic of rule modules that did not link, at the module, file
  and line the error names, with the nearest name as help when a
  relation or a field was not found.
  """
  @spec link_error(Link.Error.t()) :: Diagnostic.t()
  def link_error(%Link.Error{kind: kind} = error) do
    token =
      case kind do
        :unknown_field -> error.name <> ":"
        _other -> error.name || error.relation
      end

    code = link_code(error)

    %Diagnostic{
      severity: :error,
      code: Codes.code(code),
      message: link_message(error),
      span:
        error.file && error.line &&
          %Span{file: error.file, line: error.line, module: error.module, token: token},
      label: link_label(error),
      help: suggestion(error) || Codes.fix(code)
    }
  end

  # The nearest name, where a relation or a field was not found and one
  # is near: `nil` otherwise, and never `false`.
  # FlowLog's words for the string tests, which the surface spells as
  # Elixir spells a question, the text first.
  defp suggestion(%Link.Error{kind: :unknown_relation, name: "match"}),
    do: "a string is tested against a pattern with `matches?(text, pattern)`, the text first"

  defp suggestion(%Link.Error{kind: :unknown_relation, name: "contains"}),
    do: "a string is searched for a part with `contains?(text, part)`, the text first"

  defp suggestion(%Link.Error{kind: :unknown_relation, name: name, candidates: candidates})
       when is_binary(name),
       do: Demand.undemanded(name, candidates) || Types.nearest(name, candidates) || nil

  defp suggestion(%Link.Error{kind: :unknown_field, name: name, candidates: candidates})
       when is_binary(name),
       do: Types.nearest(name, candidates) || nil

  defp suggestion(%Link.Error{}), do: nil

  defp link_message(%Link.Error{kind: :unknown_field, relation: relation, name: field}),
    do: "relation `#{relation}` has no field `#{field}`"

  defp link_message(%Link.Error{kind: :unknown_relation, relation: relation}),
    do: "no relation is named `#{relation}`"

  defp link_message(%Link.Error{detail: detail}) when is_binary(detail), do: detail
  defp link_message(%Link.Error{message: message}), do: message

  defp link_label(%Link.Error{kind: :unknown_field, candidates: fields}),
    do: "its fields are " <> Enum.map_join(fields, ", ", &"`#{&1}`")

  defp link_label(_error), do: nil
end
