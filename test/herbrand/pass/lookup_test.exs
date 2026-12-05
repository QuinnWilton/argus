defmodule Herbrand.Pass.LookupTest do
  @moduledoc """
  Where the constructor pass puts a term's atom beside the atom the
  term stands in. A term whose fields the literals before it bind is
  looked up first, so that the atom joins on the term's id: left after
  it, an engine that joins in the written order joins the atom on what
  else it shares with the rule, and compares the term's fields with
  every row of that join. Held by the shape of the lowered rule, which
  is what an engine plans, and by no clock.
  """

  use ExUnit.Case, async: true

  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Test.Answers

  defmodule Requests do
    @moduledoc false
    use Herbrand.Rules

    type server :: mod(mod: symbol) | registered(name: symbol)
    type tag :: tag(name: symbol) | any()
    type route :: via(server: server, tag: tag) | direct()

    input requested(server: server, kind: symbol, tag: tag)
    input routed(route: route, kind: symbol)
    input request_clause(clause: symbol, mod: symbol, kind: symbol)
    input clause_call(site: symbol, clause: symbol, tag: symbol)

    relation bound_before(site: symbol, clause: symbol)
    relation bound_after(site: symbol, clause: symbol)
    relation half_bound(site: symbol, clause: symbol)
    relation nested(site: symbol, clause: symbol)
    output bound_before
    output bound_after
    output half_bound
    output nested

    rule bound_before(s, c) do
      request_clause(c, m, kind)
      clause_call(s, c, t)
      requested({:mod, m}, kind, {:tag, t})
    end

    rule bound_after(s, c) do
      requested({:mod, m}, kind, {:tag, t})
      request_clause(c, m, kind)
      clause_call(s, c, t)
    end

    rule half_bound(s, c) do
      request_clause(c, m, kind)
      requested({:mod, m}, kind, {:tag, t})
      clause_call(s, c, t)
    end

    rule nested(s, c) do
      request_clause(c, m, kind)
      clause_call(s, c, t)
      routed({:via, {:mod, m}, {:tag, t}}, kind)
    end
  end

  # The relations a rule's body reads, in its order, a constructor's by
  # its constructor's name.
  defp reads(head) do
    {:ok, lowered, _boundary} = Requests |> Link.link!() |> Answers.lowered()

    [body] =
      for %IR.Rule{heads: [%IR.Atom{relation: ^head} | _], body: body} <- lowered.statements,
          do: body

    for %IR.Atom{relation: relation} <- body do
      relation |> String.split("__") |> List.last()
    end
  end

  # Whether `first` is read ahead of `second` in a body's reads. Two
  # terms of one atom are independent, and their order is not held.
  defp ahead?(reads, first, second),
    do: Enum.find_index(reads, &(&1 == first)) < Enum.find_index(reads, &(&1 == second))

  test "a term whose fields the atoms before it bind is looked up ahead of its atom" do
    reads = reads("bound_before")

    assert Enum.take(reads, 2) == ["request_clause", "clause_call"]
    assert ahead?(reads, "mod", "requested")
    assert ahead?(reads, "tag", "requested")
  end

  test "a term whose fields nothing before it binds is taken apart after its atom" do
    reads = reads("bound_after")

    assert hd(reads) == "requested"
    assert ahead?(reads, "requested", "mod")
    assert ahead?(reads, "requested", "tag")
    assert Enum.drop(reads, 3) == ["request_clause", "clause_call"]
  end

  test "each term of an atom is placed by its own fields" do
    assert reads("half_bound") == ["request_clause", "mod", "requested", "tag", "clause_call"]
  end

  test "a term inside another is looked up first, and its id is a field the outer one has bound" do
    reads = reads("nested")

    assert Enum.take(reads, 2) == ["request_clause", "clause_call"]
    assert ahead?(reads, "mod", "via")
    assert ahead?(reads, "tag", "via")
    assert List.last(reads) == "routed"
    assert ahead?(reads, "via", "routed")
  end

  test "the lookup changes no answer" do
    inputs = %{
      "requested" => [
        [{:mod, "a"}, "call", {:tag, "x"}],
        [{:mod, "a"}, "call", {:any}],
        [{:registered, "a"}, "call", {:tag, "x"}],
        [{:mod, "b"}, "cast", {:tag, "y"}]
      ],
      "routed" => [[{:via, {:mod, "a"}, {:tag, "x"}}, "call"], [{:direct}, "call"]],
      "request_clause" => [["c1", "a", "call"], ["c2", "b", "call"], ["c3", "b", "cast"]],
      "clause_call" => [["s1", "c1", "x"], ["s2", "c1", "z"], ["s3", "c3", "y"]]
    }

    program = Link.link!(Requests)
    assert {:ok, written} = Answers.reference(program, inputs)
    assert {:ok, lowered} = Answers.hosted(program, inputs)

    assert Enum.sort(written["bound_before"]) == [["s1", "c1"], ["s3", "c3"]]
    assert written["nested"] == [["s1", "c1"]]

    assert Map.new(lowered, fn {name, rows} -> {name, Enum.sort(rows)} end) ==
             Map.new(written, fn {name, rows} -> {name, Enum.sort(rows)} end)
  end
end
