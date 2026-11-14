defmodule Argus.Schema.Types do
  @moduledoc """
  The union types a fact relation's column may be declared with.

  A column declared `{:value, type}` (`t:Argus.Schema.field_type/0`)
  holds a value of one of these: a producer hands the value
  (`{:at, site}`), and a fact file holds its id with its constructors'
  rows beside it (`Argus.Values`). `mix argus.gen.rules` declares each
  in `Argus.Rules.Types`, where the rules read it by pattern.

  No fact relation is declared with one yet, so there is none: the
  first is the step of the structured-names migration that types a
  column.
  """

  @doc "The types, in the order `Argus.Schema.types/0` lists them."
  @spec types() :: [Argus.Values.type()]
  def types, do: Argus.Schema.Reads.record("types #{__MODULE__}", [])
end
