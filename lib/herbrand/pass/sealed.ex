defmodule Herbrand.Pass.Sealed do
  @moduledoc false

  # Leaves a sealed subtype as the subtype it is to an engine.
  #
  # `type name :: subtype(symbol), made_by: [spelled]` says which rules
  # may make a value of the type, which is the checker's to hold
  # (`Herbrand.Check.Types`, `H0507`) and nothing an engine reads: a cast
  # converts nothing, and a row holds the string. FlowLog's text has no
  # word for a type's makers, so a program lowered for it declares the
  # type without them, and is then the program its text spells.
  #
  # Nothing else changes, in a component or out of one: no relation, no
  # rule, no row.

  @behaviour Herbrand.Pass

  alias Herbrand.IR

  @impl true
  def feature, do: :sealed

  @impl true
  def used?(%IR.Program{statements: statements}), do: Enum.any?(statements, &uses?/1)

  defp uses?(%IR.TypeDecl{made_by: made_by}), do: made_by != nil
  defp uses?(%IR.Component{body: body}), do: Enum.any?(body, &uses?/1)
  defp uses?(_other), do: false

  @impl true
  def lower(%IR.Program{} = program) do
    Herbrand.Pass.rewrite(program, fn
      %IR.TypeDecl{} = decl, _id -> [%{decl | made_by: nil}]
      statement, _id -> [statement]
    end)
  end
end
