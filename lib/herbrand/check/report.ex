defmodule Herbrand.Check.Report do
  @moduledoc false

  # From a fault in a statement's terms to a diagnostic: what every part
  # of the checker finds is a fault at a place of a statement (a code, a
  # message, a path below the statement), and this says where that is in
  # the source and what a reader is shown there.

  alias Herbrand.Diagnostic
  alias Herbrand.Diagnostic.Codes
  alias Herbrand.Diagnostic.Label
  alias Herbrand.Diagnostic.Span
  alias Herbrand.Link.Origins

  # ---------------------------------------------------------------------------
  # From a fault in a statement's terms to a diagnostic
  # ---------------------------------------------------------------------------

  @typedoc """
  A fault in a statement's terms: the name of its diagnostic
  (`Herbrand.Diagnostic.Codes`), a message, and a place below the
  statement.
  """
  @type fault :: %{
          required(:code) => atom(),
          required(:message) => String.t(),
          required(:at) => {Herbrand.IR.id(), String.t() | nil},
          optional(atom()) => term()
        }

  @typedoc "What the checker is asked and knows of the whole program: its options and its sources."
  @type ctx :: map()

  @doc false
  @spec diagnostic(Diagnostic.severity(), fault(), map(), ctx()) :: Diagnostic.t()
  def diagnostic(severity, fault, origin, ctx) do
    {path, token} = fault.at
    span = span(ctx, origin, path, token)

    labels =
      for {at, message} <- Map.get(fault, :labels, []),
          {at_origin, at_path, at_token} = located(at, origin),
          label_span = span(ctx, at_origin, at_path, at_token),
          do: %Label{span: label_span, message: message}

    %Diagnostic{
      severity: severity,
      code: Codes.code(fault.code),
      message: fault.message,
      span: span,
      label: fault[:label],
      labels: if(span, do: labels ++ instances(origin, ctx), else: []),
      notes: Map.get(fault, :notes, []) ++ bound(origin, ctx) ++ guarded(fault, origin, ctx),
      help: fault[:help] || Codes.fix(fault.code)
    }
  end

  # A fault in the rule a binding of an instance stands for is in a
  # rule nobody wrote: the note writes it.
  defp bound(%{id: id, via: via}, %{bindings: bindings}) do
    case bindings do
      %{{^id, ^via} => %{instance: instance, member: member, relation: relation}} ->
        [
          "the instance `#{instance}` gives its `#{member}` the relation `#{relation}`, " <>
            "which is the rule `#{instance}.#{member}(...) :- #{relation}(...)` with a " <>
            "variable for each column of `#{member}`, named as the column is"
        ]

      _other ->
        []
    end
  end

  defp bound(_origin, _ctx), do: []

  # A fault in the guard a demanded relation's rule is read with is in
  # literals nobody wrote: the note writes them.
  defp guarded(fault, origin, %{guards: guards}) do
    case guards do
      %{^origin => %{from: from, note: note}} ->
        paths = [
          elem(fault.at, 0)
          | for({{path, _token}, _message} <- Map.get(fault, :labels, []), do: path)
        ]

        if Enum.any?(paths, &match?([{:body, at} | _] when at >= from, &1)), do: [note], else: []

      _unguarded ->
        []
    end
  end

  defp guarded(_fault, _origin, _ctx), do: []

  defp located({%{} = origin, path, token}, _origin), do: {origin, path, token}
  defp located({path, token}, origin), do: {origin, path, token}

  # A component's statement is reached through the instances it is made
  # in: the innermost first.
  defp instances(%{via: via}, ctx) do
    for id <- Enum.reverse(via),
        span = span(ctx, %{id: id}, [], "instance"),
        do: %Label{span: span, message: "in the instance made here"}
  end

  defp span(%{origins: nil}, _origin, _path, _token), do: nil

  defp span(%{origins: origins}, %{id: id}, path, token) do
    case Origins.place(origins, id ++ path) do
      nil ->
        nil

      %{file: file, line: line, module: module, until: until} ->
        %Span{file: file, line: line, module: module, token: token, until: until}
    end
  end
end
