defmodule Argus.Relations.SemanticsTest do
  use ExUnit.Case, async: true

  alias Argus.Relations.Semantics
  alias Herbrand.{Check, Diagnostic, IR, Link}

  defp facts do
    for %IR.Fact{relation: relation, args: args} <- Semantics.__herbrand__(:ir).statements,
        do: {relation, Enum.map(args, & &1.value)}
  end

  defp rows(relation), do: for({^relation, row} <- facts(), do: row)

  # A table has no output of its own: it is checked inside a program
  # that reads it, the rules that specify `Argus.Instr`.
  test "a program that reads the table checks" do
    program = Link.link!(Argus.Test.Twin.Flow)
    assert Enum.filter(Check.diagnostics(program), &Diagnostic.error?/1) == []
  end

  test "every form a fact reads is a form of the table" do
    forms = MapSet.new(rows("sem_form"), fn [form] -> form end)

    for relation <- ~w(sem_width sem_flow sem_use sem_def sem_target sem_args sem_def_x sem_use_x),
        [form | _] <- rows(relation) do
      assert MapSet.member?(forms, form),
             "#{relation} reads the form #{form}, which sem_form lacks"
    end

    for [op, _name, form] <- rows("sem_named") do
      assert MapSet.member?(forms, op)
      assert MapSet.member?(forms, form)
    end
  end

  test "a form is named once, and has one width and one way out at most" do
    for relation <- ~w(sem_form sem_width sem_flow) do
      forms = Enum.map(rows(relation), &hd/1)
      assert forms == Enum.uniq(forms), "#{relation} names a form twice"
    end
  end

  test "modes and flows are the ones Argus.Instr reads" do
    for relation <- ~w(sem_use sem_def sem_target), [_form, pos, mode] <- rows(relation) do
      assert is_integer(pos) and pos >= 0
      assert mode in ~w(all even odd last notlast)
    end

    assert Enum.uniq(for [_form, flow] <- rows("sem_flow"), do: flow) -- ~w(exit stop) == []
    assert Enum.uniq(for [_cmd, role] <- rows("sem_bs"), do: role) -- ~w(extract check) == []
  end

  test "a position read by a form of fixed width is one of its operands" do
    widths = Map.new(rows("sem_width"), fn [form, width] -> {form, width} end)

    for relation <- ~w(sem_use sem_def sem_target sem_args),
        [form, pos | _] <- rows(relation),
        width = Map.get(widths, form),
        width != nil do
      assert pos < width, "#{relation}: #{form} has no operand #{pos}"
    end
  end

  test "Argus.Instr knows exactly the forms of fixed width, at that width" do
    for [form, width] <- rows("sem_width"), form not in ~w(trim bs_match) do
      op = String.to_atom(form)
      instr = fn n -> if n == 0, do: op, else: List.to_tuple([op | List.duplicate(0, n)]) end

      assert Argus.Instr.known?(instr.(width)), "#{form} with #{width} operands is not known"
      refute Argus.Instr.known?(instr.(width + 1))
    end
  end
end
