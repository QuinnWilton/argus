defmodule Herbrand.TestCheck do
  @moduledoc """
  The check a test makes before it hands a program to a reader after
  the checker: those readers take an elaborated program and nothing
  else (`Herbrand.Elaborated`).
  """

  alias Herbrand.Elaborated
  alias Herbrand.IR
  alias Herbrand.Link.Linked
  alias Herbrand.Lowered

  @doc """
  A program checked for itself (`interface: false`), elaborated. One
  already elaborated is itself, and a lowered one is the elaborated
  program it is. Raises for a program the checker refuses, with what it
  found.
  """
  @spec check!(IR.Program.t() | Linked.t() | Elaborated.t() | Lowered.t()) :: Elaborated.t()
  def check!(%Elaborated{} = elaborated), do: elaborated
  def check!(%Lowered{} = lowered), do: Lowered.elaborated(lowered)

  def check!(program) do
    case Herbrand.Check.elaborate(program, interface: false) do
      {:ok, elaborated} ->
        elaborated

      {:error, diagnostics} ->
        errors =
          for %{severity: :error, code: code, message: message} <- diagnostics,
              do: "#{code} #{message}"

        raise ArgumentError, "the program does not check: " <> Enum.join(errors, "; ")
    end
  end
end
