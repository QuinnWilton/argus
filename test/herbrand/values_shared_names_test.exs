defmodule Herbrand.ValuesSharedNamesTest do
  @moduledoc """
  Two unions that each declare a constructor of one name: a term that
  names it is of the union its place asks for (the column of its atom,
  head or fact, the field of the term around it, the other side of its
  comparison, or `as`). Held by rows: the reference engine's answer for
  the program as written is the one worked out here by hand, and the
  program lowered for an engine that holds ids answers the same. A term
  no place gives a union is refused (`H1111`).
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Test.Answers
  alias Herbrand.Test.GenerateValues
  alias Herbrand.Test.Property

  # Two unions of one constructor whose field is a list of the second
  # union's values, and a rule that builds one term inside another with
  # nothing to say which union either is of.
  defmodule Nested do
    @moduledoc false
    use Herbrand.Rules

    type first :: pair(of: first, more: seconds) | unit()
    type second :: pair(of: second, more: seconds) | unit()
    type seconds :: list(second)

    input seen(tag: number)

    relation found(tag: number)
    output found

    rule found(t) do
      seen(t)
      inner = {:pair, {:unit}, []}
      outer = {:pair, {:unit}, [inner]}
      outer != {:unit}
    end
  end

  defmodule Shared do
    @moduledoc false
    use Herbrand.Rules

    # `at` three times, of one field, of two, and of the same one field
    # again; `nowhere` twice.
    type where :: at(site: symbol) | nowhere()
    type place :: at(x: number, y: number) | home() | nowhere()
    type pin :: at(site: symbol) | dropped()
    type trip :: leg(from: where, to: pin) | stay(at: place)
    type hop :: jump(by: number) | at(site: symbol)
    type trek :: over(hop: hop) | rest()

    input seen(tag: number, where: where)
    input placed(tag: number, place: place)
    input site(tag: number, s: symbol)
    input trek(tag: number, trek: trek)

    # An atom's argument, as a pattern and as a constant.
    relation sited(tag: number, s: symbol)
    rule sited(t, s), do: seen(t, {:at, s})

    relation spot(tag: number, x: number)
    rule spot(t, x), do: placed(t, {:at, x, _})

    relation lost(tag: number, of: symbol)
    rule lost(t, "where"), do: seen(t, {:nowhere})
    rule lost(t, "place"), do: placed(t, {:nowhere})

    # A head's argument: the same spelling builds a value of each union.
    relation as_where(tag: number, where: where)
    rule as_where(t, {:at, s}), do: site(t, s)

    relation as_pin(tag: number, pin: pin)
    rule as_pin(t, {:at, s}), do: site(t, s)

    # A fact's argument.
    relation start(where: where)
    fact start({:nowhere})
    relation origin(place: place)
    fact origin({:nowhere})

    # The other side of a comparison: a variable a column types, and a
    # variable only the head types.
    relation found(tag: number, of: symbol)

    rule found(t, "where") do
      seen(t, w)
      w != {:nowhere}
    end

    rule found(t, "place") do
      placed(t, p)
      p != {:nowhere}
    end

    relation bound(tag: number, pin: pin)

    rule bound(t, p) do
      site(t, s)
      p = {:at, s}
    end

    # The field of the term around it, built and matched.
    relation trips(tag: number, trip: trip)
    rule trips(t, {:leg, {:at, s}, {:at, s}}), do: site(t, s)
    rule trips(t, {:stay, {:nowhere}}), do: placed(t, {:nowhere})

    relation from_to(tag: number, from: where, to: pin)
    rule from_to(t, from, to), do: trips(t, {:leg, from, to})

    # A negated atom, a term held apart with `_`, and an aggregate's atom.
    relation unseen(tag: number)

    rule unseen(t) do
      site(t, s)
      not seen(t, {:at, s})
    end

    relation elsewhere(tag: number)

    rule elsewhere(t) do
      placed(t, p)
      p != {:at, 0, _}
    end

    relation tally(of: symbol, n: number)

    rule tally("where", n) do
      site(_, _)
      n = count(seen(_, {:nowhere}))
    end

    rule tally("place", n) do
      site(_, _)
      n = count(placed(_, {:nowhere}))
    end

    # An inline relation, whose rule is written into a reader that
    # types nothing itself.
    relation at_site(tag: number, pin: pin), inline: true
    rule at_site(t, {:at, s}), do: site(t, s)

    relation inlined(tag: number)
    rule inlined(t), do: at_site(t, _)

    # A disjunction whose alternatives type one name apart.
    relation either(tag: number, of: symbol)

    rule either(t, of) do
      (seen(t, v) and (v = {:nowhere}) and (of = "where")) or
        (placed(t, v) and (v = {:nowhere}) and (of = "place"))
    end

    # Said outright, where no place says it.
    relation said(tag: number)

    rule said(t) do
      as_pin(t, p)
      as_where(t, w)
      p = as({:at, s}, pin)
      w = as({:at, s}, where)
    end

    # Held apart from a term whose own name one union declares, inside
    # another: the values it is none of are spelled with the union's
    # other constructors, and one of those is `at`.
    relation unjumped(tag: number)

    rule unjumped(t) do
      trek(t, k)
      k != {:over, {:jump, _}}
    end

    output unjumped
    output sited
    output spot
    output lost
    output as_where
    output as_pin
    output start
    output origin
    output found
    output bound
    output trips
    output from_to
    output unseen
    output elsewhere
    output tally
    output inlined
    output either
    output said
  end

  @inputs %{
    "seen" => [[1, {:at, "a"}], [2, {:nowhere}], [3, {:at, "c"}]],
    "placed" => [[1, {:at, 0, 5}], [2, {:nowhere}], [3, {:home}], [4, {:at, 7, 7}]],
    "site" => [[1, "a"], [3, "z"]],
    "trek" => [[1, {:over, {:jump, 2}}], [2, {:over, {:at, "a"}}], [3, {:rest}]]
  }

  @rows %{
    "sited" => [[1, "a"], [3, "c"]],
    "spot" => [[1, 0], [4, 7]],
    "lost" => [[2, "place"], [2, "where"]],
    "as_where" => [[1, {:at, "a"}], [3, {:at, "z"}]],
    "as_pin" => [[1, {:at, "a"}], [3, {:at, "z"}]],
    "start" => [[{:nowhere}]],
    "origin" => [[{:nowhere}]],
    "found" => [[1, "place"], [1, "where"], [3, "place"], [3, "where"], [4, "place"]],
    "bound" => [[1, {:at, "a"}], [3, {:at, "z"}]],
    "trips" => [
      [1, {:leg, {:at, "a"}, {:at, "a"}}],
      [2, {:stay, {:nowhere}}],
      [3, {:leg, {:at, "z"}, {:at, "z"}}]
    ],
    "from_to" => [[1, {:at, "a"}, {:at, "a"}], [3, {:at, "z"}, {:at, "z"}]],
    "unseen" => [[3]],
    "elsewhere" => [[2], [3], [4]],
    "tally" => [["place", 1], ["where", 1]],
    "inlined" => [[1], [3]],
    "either" => [[2, "place"], [2, "where"]],
    "said" => [[1], [3]],
    "unjumped" => [[2], [3]]
  }

  defp sorted({:ok, rows}), do: Map.new(rows, fn {name, rows} -> {name, Enum.sort(rows)} end)

  defp errors(program), do: program |> Check.diagnostics() |> Enum.filter(&Diagnostic.error?/1)

  defp var(name), do: %IR.Var{name: name}
  defp term(name, args), do: %IR.Construct{constructor: name, args: args}

  # The shared program with one more rule, `extra(t) :- site(t, _), <body>.`
  defp with_rule(body) do
    %IR.Program{statements: statements} = base = Link.link!(Shared)

    extra = [
      %IR.Relation{name: "extra", fields: [%IR.Field{name: "tag", type: :int32}]},
      %IR.Output{relation: "extra"},
      %IR.Rule{
        heads: [%IR.Atom{relation: "extra", args: [var("t")]}],
        body: [%IR.Atom{relation: "site", args: [var("t"), %IR.Wildcard{}]} | body]
      }
    ]

    %{base | statements: statements ++ extra}
  end

  describe "a constructor's name that two unions declare" do
    test "checks" do
      assert errors(Link.link!(Shared)) == []
    end

    test "is of the union its place asks for, to the reference engine" do
      assert Shared |> Link.link!() |> Answers.reference(@inputs) |> sorted() == @rows
    end

    test "is of the same union in the program lowered to ids" do
      program = Link.link!(Shared)
      {:ok, lowered, boundary} = Answers.lowered(program)
      {:ok, inputs} = Answers.given(@inputs, boundary)

      answer = lowered |> Answers.reference(inputs, check: false) |> Answers.decoded(boundary)
      assert sorted(answer) == @rows
    end

    test "makes values of two unions two ids, though they spell alike" do
      program = Link.link!(Shared)
      {:ok, lowered, boundary} = Answers.lowered(program)
      {:ok, inputs} = Answers.given(@inputs, boundary)
      {:ok, rows} = Answers.reference(lowered, inputs, check: false)

      # The same spelling in two columns: one row each for a tag, and
      # the id of a `where` is never the id of a `pin`.
      wheres = for [_tag, id] <- rows["as_where"], do: id
      pins = for [_tag, id] <- rows["as_pin"], do: id
      assert length(wheres) == 2 and length(pins) == 2
      assert wheres -- pins == wheres
    end
  end

  # A generated program with every union declared again under another
  # name, which nothing holds: each constructor's name is two unions'.
  defp twinned(%IR.Program{statements: statements} = program) do
    twins =
      for %IR.TypeDecl{name: name, kind: :alias, type: {:union, _}} = decl <- statements,
          do: %{decl | name: name <> "_twin", bound: nil}

    %{program | statements: twins ++ statements}
  end

  defp lowered_answer(program, inputs) do
    {:ok, lowered, boundary} = Answers.lowered(program)

    with {:ok, inputs} <- Answers.given(inputs, boundary) do
      lowered
      |> Answers.reference(inputs, check: false)
      |> Answers.decoded(boundary)
      |> Answers.written(program)
    end
  end

  describe "a union nothing holds that declares every name again" do
    property "changes no answer of a program whose terms each have a place" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.program(),
              max_runs: Property.runs(40)
            ) do
        twin = twinned(program)

        case twin |> errors() |> Enum.map(& &1.code) |> Enum.uniq() do
          [] ->
            written = Answers.reference(program, inputs)

            assert Answers.reference(twin, inputs) == written,
                   "the reference engine reads a shared name otherwise:\n" <>
                     Property.show(program, :values)

            assert lowered_answer(twin, inputs) == lowered_answer(program, inputs),
                   "the lowering reads a shared name otherwise:\n" <>
                     Property.show(program, :values)

          # Two terms compared with each other say no union between them.
          ["H1111"] ->
            :ok
        end
      end
    end

    test "leaves most generated programs checked, and refuses the rest for a term of no place" do
      :rand.seed(:exsss, {7, 8, 9})
      choices = fn -> for _ <- 1..500, do: :rand.uniform(256) - 1 end
      programs = for _ <- 1..60, do: twinned(GenerateValues.build(choices.()).program)

      codes =
        Enum.map(programs, fn twin -> twin |> errors() |> Enum.map(& &1.code) |> Enum.uniq() end)

      assert Enum.all?(codes, &(&1 in [[], ["H1111"]]))
      assert Enum.count(codes, &(&1 == [])) * 2 > length(codes)
    end
  end

  describe "the generated programs" do
    # `Herbrand.Test.GenerateValues` declares a second union under three
    # of the first's names, so every property over its programs holds
    # the lowering to the definition where a name is two unions'. This is
    # what that is worth: the rules are drawn, their terms are of both
    # unions, and each of the places the generator knows is reached.
    test "hold one name as two unions' in every place the generator draws" do
      :rand.seed(:exsss, {3, 1, 4})
      choices = fn -> for _ <- 1..500, do: :rand.uniform(256) - 1 end
      programs = for _ <- 1..200, do: GenerateValues.build(choices.()).program

      both =
        Enum.count(programs, fn program ->
          assert errors(program) == []
          said = said_unions(Herbrand.Values.Resolve.program(program))
          "item" in said and "mark" in said
        end)

      assert both * 3 > length(programs)

      # A rule of the shared layer by what its body and head hold.
      shapes =
        for %IR.Program{statements: statements} <- programs,
            %IR.Rule{heads: [%IR.Atom{relation: "m" <> _, args: head}], body: body} <- statements,
            uniq: true,
            do: {length(head), Enum.map(body, &shape/1)}

      assert Enum.any?(shapes, fn {_width, body} -> :negated in body end)
      assert Enum.any?(shapes, fn {_width, body} -> :apart in body end)
      assert Enum.any?(shapes, fn {_width, body} -> :given in body end)
      assert Enum.any?(shapes, fn {_width, body} -> :counted in body end)
    end
  end

  # The unions the terms of a resolved program say they are of.
  defp said_unions(%IR.Program{statements: statements}) do
    for %IR.Rule{heads: heads, body: body} <- statements,
        literal <- heads ++ body,
        union <- said_in(literal),
        uniq: true,
        do: union
  end

  defp said_in(%IR.Construct{type: type, args: args}),
    do: if(type, do: [type], else: []) ++ Enum.flat_map(args, &said_in/1)

  defp said_in(%IR.Atom{args: args}), do: args |> IR.values() |> Enum.flat_map(&said_in/1)
  defp said_in(%IR.Not{literal: literal}), do: said_in(literal)
  defp said_in(%IR.Aggregate{body: body}), do: Enum.flat_map(body, &said_in/1)
  defp said_in(%IR.Compare{left: left, right: right}), do: said_in(left) ++ said_in(right)
  defp said_in(%_struct{} = value), do: value |> IR.parts() |> Enum.flat_map(&said_in/1)
  defp said_in(_other), do: []

  defp shape(%IR.Not{}), do: :negated
  defp shape(%IR.Atom{}), do: :atom
  defp shape(%IR.Compare{op: :ne}), do: :apart
  defp shape(%IR.Compare{right: %IR.Aggregate{}}), do: :counted
  defp shape(%IR.Compare{op: :eq}), do: :given
  defp shape(_other), do: :other

  describe "a term no place gives a union" do
    test "is refused where two terms are compared with each other" do
      program =
        with_rule([%IR.Compare{op: :ne, left: term("nowhere", []), right: term("nowhere", [])}])

      assert [%Diagnostic{code: "H1111", message: message, help: help}] = errors(program)
      assert message =~ "`:nowhere`"
      assert message =~ "`where`" and message =~ "`place`"
      assert help =~ "as("
    end

    test "is refused where it is compared with a variable nothing types" do
      program =
        with_rule([
          %IR.Compare{op: :eq, left: var("v"), right: term("at", [%IR.Str{value: "a"}])},
          %IR.Compare{op: :ne, left: var("v"), right: term("at", [%IR.Str{value: "b"}])}
        ])

      assert Enum.map(errors(program), & &1.code) |> Enum.uniq() == ["H1111"]
    end

    # The checker reads such a term on as the first union's, and a rule
    # that also uses it where another union is held was reported a
    # second time, for the guess (found by the twin property, at seed
    # 572650: the second term holds the first in a list of the other
    # union's).
    test "is reported once, and not again where the term is used as another union's" do
      program = Link.link!(Nested)
      assert program |> errors() |> Enum.map(& &1.code) |> Enum.uniq() == ["H1111"]
    end

    test "is no fault where one union alone declares the name" do
      program =
        with_rule([%IR.Compare{op: :ne, left: term("home", []), right: term("home", [])}])

      assert errors(program) == []
    end

    test "is refused by lowering too, for a program that was not checked" do
      program =
        with_rule([%IR.Compare{op: :ne, left: term("nowhere", []), right: term("nowhere", [])}])

      unchecked = Herbrand.Elaborated.unchecked(program)

      assert_raise Herbrand.Pass.Error, ~r/H1111/, fn ->
        Herbrand.Pass.lower(unchecked, :flowlog)
      end

      # It is the program's fault and is answered as one.
      assert {:error, {:unlowered, message}} = Herbrand.FlowLog.prepare(unchecked)
      assert message =~ "H1111"
    end
  end

  describe "a term where another type is held" do
    test "is said of the place, whichever unions declare the name" do
      program =
        with_rule([%IR.Atom{relation: "site", args: [var("t"), term("nowhere", [])]}])

      assert [%Diagnostic{code: "H1109", message: message}] = errors(program)
      assert message =~ "`symbol`"
    end

    test "names the union asked for when it declares no such constructor" do
      program =
        with_rule([%IR.Atom{relation: "seen", args: [var("t"), term("home", [])]}])

      assert [%Diagnostic{code: "H1109", message: message}] = errors(program)
      assert message =~ "`place`" and message =~ "`where`"
    end
  end

  describe "one union that declares a name twice" do
    test "is refused" do
      program = %IR.Program{
        statements: [
          %IR.TypeDecl{
            name: "shape",
            kind: :alias,
            type: {:union, [{"dot", []}, {"dot", [{"r", :int32}]}]}
          },
          %IR.Relation{name: "out", fields: [%IR.Field{name: "shape", type: {:named, "shape"}}]},
          %IR.Output{relation: "out"},
          %IR.Fact{relation: "out", args: [term("dot", [])]}
        ]
      }

      assert [%Diagnostic{code: "H1103", message: message} | _] = errors(program)
      assert message =~ "`dot` is declared twice"
    end
  end
end
