defmodule Herbrand.ClosedTest do
  @moduledoc """
  A closed program (`H008`): every relation a rule reads is derived in
  it, given to it, or shared with the program that derives it.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Link
  alias Herbrand.Program

  defmodule Graph do
    use Herbrand.Rules

    relation raw(from: symbol, to: symbol), mode: :mutable
    input raw

    relation link(from: symbol, to: symbol), shared: true
  end

  defmodule Producer do
    use Herbrand.Rules

    include Herbrand.ClosedTest.Graph

    rule link(f, t), do: raw(f, t)
    output link, file: "link.facts"
  end

  # Reads a relation nothing derives, which is not shared.
  defmodule Orphan do
    use Herbrand.Rules

    include Herbrand.ClosedTest.Graph

    relation ghost(node: symbol)
    relation seen(node: symbol)

    relation out(node: symbol)
    rule out(t), do: ghost(t)
    rule out(t), do: link(_, t)
    output out
  end

  defmodule ProducerProgram do
    use Herbrand.Program, entry: Herbrand.ClosedTest.Producer
  end

  defmodule OrphanProgram do
    use Herbrand.Program, entry: Herbrand.ClosedTest.Orphan
  end

  defmodule OpenProgram do
    use Herbrand.Program, entry: Herbrand.ClosedTest.Orphan, closed: false
  end

  defmodule Ghosts do
    use Herbrand.Rules

    relation raw(node: symbol), mode: :mutable
    input raw
    relation ghost(node: symbol)
    rule ghost(n), do: raw(n)
    output ghost
  end

  describe "a relation nothing derives (H008)" do
    test "is an error of a closed program, at its declaration" do
      linked = Link.trace!(Orphan)

      assert [
               %{
                 severity: :error,
                 code: "H008",
                 message: "relation `ghost` is read, and nothing derives it or gives it",
                 span: %{module: Orphan, token: "ghost"},
                 help: help
               }
             ] = Check.diagnostics(linked, closed: true) |> Enum.filter(&(&1.severity == :error))

      assert help =~ "shared: true"
    end

    test "is none where FlowLog's own rules are asked, and none of a relation nothing reads" do
      found = Check.diagnostics(Link.trace!(Orphan))
      refute Check.errors?(found)

      # `seen` is declared, underived and unread: a warning (H051) at most.
      closed = Check.diagnostics(Link.trace!(Orphan), closed: true)
      assert [%{code: "H051"}] = Enum.filter(closed, &(&1.message =~ "`seen`"))
    end

    test "a program module asks, unless it says it is open" do
      assert ["H008"] =
               for(%{severity: :error, code: code} <- Program.check(OrphanProgram), do: code)

      refute Check.errors?(Program.check(OpenProgram))
      refute Check.errors?(Program.check(ProducerProgram))
    end

    test "the project names the modules that derive a relation of that name" do
      linked = Link.trace!(Orphan)
      other = Link.trace!(Ghosts)

      checked = %{
        Orphan => {Map.keys(linked.modules), Check.diagnostics(linked, closed: true)},
        Ghosts => {Map.keys(other.modules), Check.diagnostics(other, closed: true)}
      }

      assert [%{notes: notes}] =
               Enum.filter(Check.project(checked)[Orphan], &(&1.code == "H008"))

      assert List.last(notes) ==
               "in this project, `Herbrand.ClosedTest.Ghosts` derives a relation of this name"

      # Alone, the project knows of no module that derives it.
      alone = Map.take(checked, [Orphan])
      assert [%{notes: [_one]}] = Enum.filter(Check.project(alone)[Orphan], &(&1.code == "H008"))
    end
  end
end
