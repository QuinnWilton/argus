defmodule Herbrand.Test.Asked do
  @moduledoc """
  What the tests of relations asked for (`relations:`,
  `Herbrand.Elaborated.answering/2`) share: the relations `:all` asks a
  program for beside its outputs, those of them an engine's file holds,
  and the program rewritten to declare a relation an output, which is
  what asking for one is held to.
  """

  alias Herbrand.Check
  alias Herbrand.Diagnostic.Codes
  alias Herbrand.Elaborated
  alias Herbrand.IR

  # What the check refuses an output for, as one an engine hosts, that
  # it accepts of a relation no file holds.
  @unheld Enum.map([:io_without_columns, :io_column_type, :io_boolean_field], &Codes.code/1)

  @doc """
  The relations `:all` asks an elaborated program for beside its
  outputs, by the names it declares them with, in its order.
  """
  @spec beside_outputs(Elaborated.t()) :: [String.t()]
  def beside_outputs(%Elaborated{} = elaborated) do
    outputs = outputs(elaborated)
    outputs(Elaborated.answering(elaborated, :all)) -- outputs
  end

  @doc "The relations an elaborated program declares outputs, in its order."
  @spec outputs(Elaborated.t()) :: [String.t()]
  def outputs(%Elaborated{program: %IR.Program{statements: statements}}),
    do: for(%IR.Output{relation: relation} <- statements, do: relation)

  @doc """
  Whether an engine's file holds the relation's rows: whether the check
  of a program an engine hosts (`interface: true`) accepts the relation
  as an output. Asked of the relation alone, whatever else that check
  would say of the program.
  """
  @spec held?(Elaborated.t(), String.t()) :: boolean()
  def held?(%Elaborated{} = elaborated, relation) do
    asking = Elaborated.linked(Elaborated.answering(elaborated, [relation]))

    asking
    |> Check.diagnostics(interface: true, of: :all)
    |> Enum.all?(&(&1.code not in @unheld or not (&1.message =~ "`#{relation}`")))
  end

  @doc "The written program with `relation` declared an output after its statements."
  @spec declared_output(IR.Program.t(), String.t()) :: IR.Program.t()
  def declared_output(%IR.Program{statements: statements} = program, relation),
    do: %{program | statements: statements ++ [%IR.Output{relation: relation}]}
end
