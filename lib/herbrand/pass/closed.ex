defmodule Herbrand.Pass.Closed do
  @moduledoc false

  # Leaves a closed type as the subtype of `symbol` it is to an engine.
  #
  # `type restart :: one_of("permanent", "transient")` lists the strings
  # a program may write where the type is held, which is the checker's
  # to hold (`Herbrand.Check.Types`, `H0505`) and nothing an engine
  # reads: a row holds the string. FlowLog's text has no word for the
  # members, so a program lowered for it declares the type without
  # them, and is then the program its text spells: read back, checked
  # again, or compared with what an engine accepts, it is one program.
  #
  # Nothing else changes, in a component or out of one: no relation, no
  # rule, no row.

  @behaviour Herbrand.Pass

  alias Herbrand.IR

  @impl true
  def feature, do: :closed

  @impl true
  def used?(%IR.Program{statements: statements}), do: Enum.any?(statements, &uses?/1)

  defp uses?(%IR.TypeDecl{members: members}), do: members != nil
  defp uses?(%IR.Component{body: body}), do: Enum.any?(body, &uses?/1)
  defp uses?(_other), do: false

  @impl true
  def lower(%IR.Program{} = program) do
    Herbrand.Pass.rewrite(program, fn
      %IR.TypeDecl{} = decl, _id -> [%{decl | members: nil}]
      statement, _id -> [statement]
    end)
  end
end
