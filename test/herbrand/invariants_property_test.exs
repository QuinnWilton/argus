defmodule Herbrand.InvariantsPropertyTest do
  @moduledoc """
  What holds of every program, stated as properties over generated
  programs of every family (`Herbrand.Test.Invariants`): none names a
  row, a text or a count.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Diagnostic.Codes
  alias Herbrand.IR
  alias Herbrand.Reference
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Demanded
  alias Herbrand.Test.DemandNegated
  alias Herbrand.Test.GenerateSealed
  alias Herbrand.Test.GenerateValues
  alias Herbrand.Test.Ids
  alias Herbrand.Test.Invariants
  alias Herbrand.Test.Mutate
  alias Herbrand.Test.PreferRecursive
  alias Herbrand.Test.Property
  alias Herbrand.Test.Regressions

  defp runs(default), do: Property.runs(default)

  describe "type soundness" do
    property "an accepted program runs every way, and every row is of its column's type" do
      table = Invariants.codes()

      check all(
              generated <- Invariants.programs(),
              max_runs: runs(300),
              max_shrinking_steps: Property.shrinks()
            ) do
        shown = Invariants.show(generated)
        # A generated program's recursions end, whatever the checker
        # warns of the values they build.
        verdict = Invariants.refusal(generated.program, table)
        assert verdict in [:accepted, :unbounded], shown.()
        Invariants.runs!(generated.program, generated.inputs, shown)
      end
    end
  end

  describe "type parameters" do
    property "a component's type left to its instances and given there is the type written in" do
      table = Invariants.codes()

      check all(
              generated <- Invariants.programs([:plain, :featured]),
              pick <- integer(0..7),
              max_runs: runs(200),
              max_shrinking_steps: Property.shrinks()
            ) do
        %{program: program, inputs: inputs} = generated

        case Invariants.parameterized(program, pick) do
          :none ->
            :ok

          opened ->
            shown = fn ->
              Invariants.show(generated).() <> "\nwith a type left open:\n" <> inspect(opened)
            end

            verdict = Invariants.refusal(program, table)

            assert Invariants.refusal(opened, table) == verdict,
                   "with a type left open it is #{inspect(Invariants.refusal(opened, table))} " <>
                     "and written #{inspect(verdict)}\n" <> shown.()

            if verdict == :accepted do
              # The instance holds the parameter as an alias of the type
              # it was given, and nothing else of the program moves.
              written = Herbrand.TestCheck.check!(program).program.statements
              given = Herbrand.TestCheck.check!(opened).program.statements

              aliases =
                for %IR.TypeDecl{kind: :alias, name: name, type: type} <- given,
                    name =~ ~r/\.left_open_\w+$/,
                    into: %{},
                    do: {{:named, name}, type}

              assert aliases != %{}, shown.()

              closed =
                for statement <- given,
                    not match?(
                      %IR.TypeDecl{name: name} when is_map_key(aliases, {:named, name}),
                      statement
                    ) do
                  case statement do
                    %IR.Relation{fields: fields} = relation ->
                      fields = Enum.map(fields, &%{&1 | type: Map.get(aliases, &1.type, &1.type)})
                      %{relation | fields: fields}

                    other ->
                      other
                  end
                end

              assert closed == written, shown.()

              assert Answers.reference(opened, inputs) == Answers.reference(program, inputs),
                     shown.()

              Invariants.runs!(opened, inputs, shown)
            end
        end
      end
    end
  end

  describe "sealed and closed types" do
    property "a forging rule is refused, a given kind that is no member is refused, and an accepted program holds only what it was given" do
      table = Invariants.codes()

      check all(
              generated <- GenerateSealed.program(),
              max_runs: runs(400),
              max_shrinking_steps: Property.shrinks()
            ) do
        %{program: program, inputs: inputs, kept: kept} = generated
        shown = Invariants.show(Map.put(generated, :family, :sealed))

        case Invariants.refusal(program, table) do
          {:refused, codes} ->
            assert :forge in kept,
                   "refused with no rule that forges: #{inspect(codes)} #{inspect(kept)}\n" <>
                     shown.()

          :accepted ->
            refute :forge in kept, "accepted with a rule that forges\n" <> shown.()

            # A kind that is no member, given to an input the program
            # reads, in a column, a union value or a list: the rows are
            # refused where they are given, by the reference engine and
            # on the way to a FlowLog engine alike, and each says the
            # input, the column and the string.
            read =
              Herbrand.Reference.Plan.build(Herbrand.Elaborated.unchecked(program).program).relations

            strays =
              for {relation, _column, _kind} = stray <- GenerateSealed.strays(program, inputs),
                  is_map_key(read, relation),
                  do: stray

            checked = Herbrand.TestCheck.check!(program)
            {:ok, prepared} = Herbrand.FlowLog.prepare(checked)
            given = Herbrand.FlowLog.inputs(prepared, inputs)

            if strays != [] do
              assert {:error, %Reference.Error{kind: :bad_input, message: message}} =
                       Reference.solve(checked, inputs),
                     shown.()

              assert {:error, {:bad_input, at_engine}} = given, shown.()

              # The two say one thing of the rows, and it names the
              # column and the string.
              assert message == at_engine, shown.()

              assert Enum.any?(strays, fn {relation, column, kind} ->
                       message =~ ", `#{column}`, of the input `#{relation}`" and
                         String.starts_with?(message, inspect(kind))
                     end),
                     message <> "\n" <> shown.()
            else
              assert {:ok, _files} = given, shown.()
              closed_held!(program, inputs, shown)
            end
        end
      end
    end

    # What an accepted program holds of the two types, over inputs
    # whose every kind is a member where the program reads it.
    defp closed_held!(program, inputs, shown) do
      {:ok, rows} = Invariants.solved!(program, inputs, shown)

      # A name is an input's, a fact's or the maker's.
      names =
        GenerateSealed.held(program, inputs, :sealed) ++
          GenerateSealed.stated(program, :sealed) ++
          GenerateSealed.held(program, Map.take(rows, ["made"]), :sealed)

      assert GenerateSealed.held(program, rows, :sealed) -- names == [], shown.()

      # A kind is a member, in every row: no rule makes another, and no
      # input the program reads was given one.
      assert GenerateSealed.held(program, rows, :closed) -- GenerateSealed.members() == [],
             shown.()

      Invariants.runs!(program, inputs, shown)
    end

    test "the generated programs are refused and accepted, and some would make a value of the closed type" do
      programs = Property.draw(GenerateSealed.program(), 400)
      count = fn sort -> Enum.count(programs, &(sort in &1.kept)) end

      # Each is some of the programs, by margins no run of the
      # generator comes near.
      assert count.(:forge) > 0

      assert Enum.any?(GenerateSealed.menu(), fn {sort, rule} ->
               sort == :forge and hd(rule.heads).relation == "forge_made_kind"
             end)

      assert Enum.count(programs, &(&1.kept == [:out])) > 200
      assert Enum.any?(GenerateSealed.menu(), &match?({:forge, _}, &1))

      # Some are given a kind that is no member, in a column, in a
      # union value and in a list, and most are given none.
      strays = for made <- programs, do: GenerateSealed.strays(made.program, made.inputs)
      assert Enum.count(strays, &(&1 == [])) > 200

      for input <- ~w[tagged painted mixed] do
        assert Enum.any?(strays, &List.keymember?(&1, input, 0)), input
      end
    end
  end

  describe "demand" do
    property "a demanded relation holds the undemanded one's rows at the keys asked for" do
      table = Invariants.codes()

      check all(
              demanded <- Demanded.program(),
              demanded != :none,
              part <- integer(0..3),
              max_runs: runs(200),
              max_shrinking_steps: Property.shrinks()
            ) do
        %{written: written, program: program, inputs: inputs, relation: relation, key: key} =
          demanded

        shown = Invariants.show(%{program: program, inputs: inputs, family: :demand}, relation)

        # A relation no output depends on is not solved, and is no
        # relation to compare.
        with :accepted <- Invariants.refusal(program, table),
             {:ok, %{^relation => _rows} = whole} <-
               Reference.solve(Herbrand.Elaborated.unchecked(written), inputs, relations: :all) do
          keys = whole |> Map.fetch!(relation) |> Enum.map(&Enum.at(&1, key)) |> Enum.uniq()

          # With what asks left out (here, the input that holds the keys)
          # the relation would hold no row in any solve: where a rule
          # reads it the checker refuses the program for that, and where
          # none does there is nothing to ask for.
          demand_relation = Demanded.asked()

          unasked = %{
            program
            | statements:
                Enum.reject(
                  program.statements,
                  &match?(%IR.Input{relation: ^demand_relation}, &1)
                )
          }

          # Read in the program as its instances make it: a component's
          # rule reads what its instance names.
          read? =
            Enum.any?(Herbrand.Program.instantiate(program).rules, fn {%IR.Rule{body: body},
                                                                       _origin} ->
              Enum.any?(IR.body_references(body), fn {_how, name} -> name == relation end)
            end)

          nothing_asks =
            for %{severity: :error, code: code} <-
                  Herbrand.Check.diagnostics(unasked, interface: false),
                code == Codes.code(:demand_unasked),
                do: code

          refused? = nothing_asks != []

          assert refused? == read?,
                 "refused as asked by nothing: #{refused?}; read: #{read?}\n" <> shown.()

          # Asked for every key it has, the relation is the relation: the
          # program answers as the one with no demand.
          all = Map.put(inputs, Demanded.asked(), Enum.map(keys, &[&1]))

          assert Answers.reference(program, all, check: false) ==
                   Answers.reference(written, inputs, check: false),
                 shown.()

          # Asked for some, it holds the rows of those keys, where its
          # rules read no row of its own at another key.
          asked = Enum.take_every(keys, part + 1)
          some = Map.put(inputs, Demanded.asked(), Enum.map(asked, &[&1]))

          case Reference.solve(Herbrand.Elaborated.unchecked(program), some, relations: :all) do
            {:ok, rows} ->
              held = Map.get(rows, relation, [])
              expected = Demanded.restricted(Map.fetch!(whole, relation), key, asked)

              cond do
                not demanded.recursive? -> assert held == expected, shown.()
                not demanded.lattice? -> assert held -- expected == [], shown.()
                true -> :ok
              end

              Invariants.passes_agree!(program, some, shown)

            _stop ->
              :ok
          end
        end
      end
    end

    property "a negation or a count of a demanded relation answers as of the relation with no demand where its rule asks, and otherwise at a key it does not ask for" do
      table = Invariants.codes()
      warning = Codes.code(:demand_negated)

      check all(
              generated <- DemandNegated.program(),
              max_runs: runs(300),
              max_shrinking_steps: Property.shrinks()
            ) do
        %{program: program, twin: twin, inputs: inputs, reader: reader, sort: sort} = generated

        shown = Invariants.show(%{program: program, inputs: inputs, family: :demand}, reader)
        assert Invariants.refusal(program, table) == :accepted, shown.()

        # The checker warns of the rule that does not ask, and of no
        # rule that does.
        warned? =
          Enum.any?(Herbrand.Check.diagnostics(program, interface: false), &(&1.code == warning))

        assert warned? == (sort == :unasked), "warned: #{warned?}\n" <> shown.()

        assert {:ok, %{^reader => demanded}} = Answers.reference(program, inputs, check: false)

        # The twin: the same program, where what the reader negates or
        # counts is the relation with no demand.
        assert {:ok, %{^reader => plain} = rows} =
                 Reference.solve(Herbrand.Elaborated.unchecked(twin), inputs, relations: :all)

        all = Map.get(rows, DemandNegated.all(), [])

        case sort do
          # A rule that asks negates or counts the demanded relation
          # only where it holds what the relation with no demand does.
          :asked ->
            assert demanded == plain, shown.()

          # A rule that does not ask answers otherwise exactly where the
          # inputs hold a key it reads and nothing asked for, at which
          # the relation has a row: there the negation holds, and the
          # count is of none, because nothing asked.
          :unasked ->
            unasked? = DemandNegated.unasked_key?(reader, inputs, all)

            assert demanded != plain == unasked?,
                   "a key nothing asked for: #{unasked?}\n" <> shown.()

          # A count that ranges over the key counts the rows the
          # demanded relation holds: it is held to nothing of the
          # relation with no demand.
          :ranging ->
            :ok
        end

        # The help for a count, followed: the atom of the keys asked for
        # inside the count. It is said of the rule that is warned of,
        # where it ends the warning, and it changes no answer of any
        # rule that counts, warned of or not.
        if helped = DemandNegated.helped(program, reader) do
          assert Invariants.refusal(helped, table) == :accepted, shown.()

          refute Enum.any?(
                   Herbrand.Check.diagnostics(helped, interface: false),
                   &(&1.code == warning)
                 ),
                 "the help followed is still warned of\n" <> shown.()

          assert {:ok, %{^reader => ^demanded}} =
                   Answers.reference(helped, inputs, check: false),
                 "the help followed answers otherwise\n" <> shown.()
        end

        Invariants.passes_agree!(program, inputs, shown)
      end
    end

    test "the generated readers ask and do not, and the inputs hold a key nothing asked for or none" do
      generated = Property.draw(DemandNegated.program(), 600)
      sorts = Enum.frequencies_by(generated, & &1.sort)
      assert sorts.asked > 50 and sorts.unasked > 50 and sorts.ranging > 50

      # The help can be followed for every reader that counts at a key.
      counting = Enum.count(generated, &(DemandNegated.helped(&1.program, &1.reader) != nil))
      assert counting > 50

      # Every reader of the menu is drawn.
      assert generated |> Enum.map(& &1.reader) |> Enum.uniq() |> Enum.sort() ==
               DemandNegated.readers() |> Enum.map(&elem(&1, 0)) |> Enum.sort()

      met =
        for %{sort: :unasked} = made <- generated do
          {:ok, rows} =
            Reference.solve(Herbrand.Elaborated.unchecked(made.twin), made.inputs,
              relations: :all
            )

          DemandNegated.unasked_key?(made.reader, made.inputs, rows[DemandNegated.all()])
        end

      # The draw is the suite's seed's (`Property.draw/2`), so a count
      # that falls short does so again at its seed. Over the sweep's
      # seeds a draw of this size meets each case some seventy times.
      assert Enum.count(met, & &1) > 20
      assert Enum.count(met, &(not &1)) > 20
    end

    test "the generated programs demand relations of every sort, and most are accepted" do
      table = Invariants.codes()
      demanded = Demanded.program() |> Enum.take(300) |> Enum.reject(&(&1 == :none))
      accepted = Enum.filter(demanded, &(Invariants.refusal(&1.program, table) == :accepted))
      count = fn sort -> Enum.count(accepted, sort) end

      assert length(accepted) > 100
      assert count.(& &1.recursive?) > 0
      assert count.(&(not &1.recursive?)) > 0
      assert count.(& &1.lattice?) > 0
    end
  end

  describe "a preference inside a recursion" do
    property "is refused where a recursion derives the relation and nowhere else, and the " <>
               "negation written in its place runs" do
      table = Invariants.codes()

      check all(
              generated <- PreferRecursive.program(),
              max_runs: runs(200),
              max_shrinking_steps: Property.shrinks()
            ) do
        %{program: program, twin: twin, inputs: inputs, way: way} = generated
        shown = Invariants.show(Map.put(generated, :family, :featured))
        shown_twin = Invariants.show(%{program: twin, inputs: inputs, family: :plain})

        if PreferRecursive.recursive?(way) do
          assert Invariants.refusal(program, table) == {:refused, ["H0805"]}, shown.()
        else
          assert Invariants.refusal(program, table) == :accepted, shown.()
          Invariants.runs!(program, inputs, shown)
          Invariants.passes_agree!(program, inputs, shown)

          # Above a recursion a preference is the negations an author
          # would write: each later tier where no earlier one derives.
          assert Answers.reference(program, inputs) == Answers.reference(twin, inputs),
                 shown.() <> "\nthe twin:\n" <> shown_twin.()
        end

        # The program written with no preference stands inside the
        # recursion and out of it.
        assert Invariants.refusal(twin, table) == :accepted, shown_twin.()
        Invariants.runs!(twin, inputs, shown_twin)
      end
    end

    test "the generated programs derive `asked` each way, and the preference decides rows" do
      made = Property.draw(PreferRecursive.program(), 600)

      for way <- PreferRecursive.ways() do
        assert Enum.count(made, &(&1.way == way and length(&1.tiers) > 1)) > 40
      end

      # Some program above a recursion keeps a row of a later tier, and
      # some loses one to an earlier tier.
      rows = fn program, inputs ->
        {:ok, %{"site" => rows}} = Answers.reference(program, inputs, check: false)
        Enum.sort(rows)
      end

      decided =
        for %{way: way, program: program, inputs: inputs} <- made,
            not PreferRecursive.recursive?(way) do
          kept = rows.(program, inputs)

          every =
            rows.(
              %{
                program
                | statements:
                    Enum.map(program.statements, fn
                      %IR.Relation{prefer: by} = relation when by != nil ->
                        %{relation | prefer: nil}

                      %IR.Rule{} = rule ->
                        %{rule | tier: 0}

                      statement ->
                        statement
                    end)
              },
              inputs
            )

          %{later?: Enum.any?(kept, fn [_f, _s, t] -> t in ~w[own any] end), lost?: kept != every}
        end

      # The draw is the suite's seed's (`Property.draw/2`), so a count
      # that falls short does so again at its seed.
      assert Enum.count(decided, & &1.later?) > 40
      assert Enum.count(decided, & &1.lost?) > 20
    end
  end

  describe "ids" do
    property "a value's id is the one its statement gives, and two values share one only " <>
               "when they are one value" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.program(),
              max_runs: runs(100),
              max_shrinking_steps: Property.shrinks()
            ) do
        {:ok, _lowered, boundary} = Answers.lowered(program)
        schema = boundary.schema

        # Inputs with a list past its type's bound hold no value to give an id.
        given =
          case Answers.given(inputs, boundary) do
            {:ok, _rows} -> Ids.given(inputs, boundary)
            {:bound, _type} -> []
          end

        held =
          for {type, value} <- given do
            id = Herbrand.Values.id(value, Herbrand.Values.type(schema, type))

            assert id == Ids.id(value, type, schema),
                   "#{inspect(value)} of #{inspect(type)} has another id than its statement gives"

            assert Herbrand.Values.id?(id)
            {Herbrand.Values.Schema.kind(schema, type), id, value}
          end

        # Equal ids of one type are one value: nothing else tells two apart.
        for {{_type, id}, values} <-
              Enum.group_by(held, fn {type, id, _value} -> {type, id} end, &elem(&1, 2)) do
          assert [_one] = Enum.uniq(values), "two values under the id #{id}"
        end
      end
    end

    property "an id a solve writes is the id of the value it is read back as, built or given" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.program(),
              max_runs: runs(100),
              max_shrinking_steps: Property.shrinks()
            ) do
        {:ok, prepared} = Herbrand.FlowLog.prepare(Herbrand.TestCheck.check!(program))

        with {:ok, given} <- Answers.given(inputs, prepared.boundary) do
          assert Ids.same(prepared, Answers.solved(prepared, given)) == :ok,
                 "#{Property.show(program, :values)}\ninputs: #{inspect(inputs, limit: :infinity)}"
        end
      end
    end
  end

  describe "passes" do
    property "each pass alone, all together and FlowLog's choice keep a program's answers" do
      check all(
              generated <- Invariants.programs([:plain, :featured, :dialect, :values]),
              max_runs: runs(400),
              max_shrinking_steps: Property.shrinks()
            ) do
        Invariants.passes_agree!(generated.program, generated.inputs, Invariants.show(generated))
      end
    end
  end

  describe "mutation" do
    property "a mutant of an accepted program is refused with a code, or accepted and runs" do
      table = Invariants.codes()

      check all(
              generated <- Invariants.programs(),
              kind <- member_of(Mutate.kinds() ++ Mutate.nominal_kinds()),
              pick <- integer(0..10_000),
              max_runs: runs(300),
              # A mutant that is not done in its time is run to that time
              # again at every step.
              max_shrinking_steps: 12
            ) do
        mutated =
          Invariants.within(3, Invariants.show(generated, "#{kind} #{pick}"), fn ->
            Mutate.mutate(generated.program, kind, pick)
          end)

        with {:ok, what, mutant} <- mutated do
          shown = Invariants.show(%{generated | program: mutant}, what)

          Invariants.within(3, shown, fn ->
            case Invariants.refusal(mutant, table) do
              {:refused, _codes} -> :ok
              :unbounded -> :ok
              :accepted -> Invariants.mutant_runs!(mutant, generated.inputs, shown)
            end
          end)
        end
      end
    end

    property "a mutant refused as unsafe is refused still with every rule made impossible" do
      table = Invariants.codes()
      never = %IR.Compare{op: :lt, left: %IR.Int{value: 1}, right: %IR.Int{value: 1}}

      check all(
              generated <- Invariants.programs(),
              pick <- integer(0..10_000),
              max_runs: runs(300),
              max_shrinking_steps: 12
            ) do
        with {:ok, what, mutant} <- Mutate.mutate(generated.program, :rename_variable, pick),
             {:refused, codes} <- Invariants.refusal(mutant, table),
             true <- Enum.any?(codes, &(&1 in ["H0601", "H0602"])) do
          # A comparison of constants that never holds takes no variable's
          # value away and gives none: what was unbound is unbound.
          impossible = %{mutant | statements: never(mutant.statements, never)}

          # Refused, and for the variable: a program of rules that
          # derive nothing is refused for other faults too (an output
          # nothing derives), which would hold this were it all that
          # was asked.
          assert {:refused, after_codes} = Invariants.refusal(impossible, table)

          assert "H0614" in after_codes,
                 "refused with #{inspect(codes)} as it stood, and with " <>
                   "#{inspect(after_codes)} once impossible\n" <>
                   Invariants.show(%{generated | program: impossible}, what).()
        end
      end
    end

    # Every rule, a component's among them, with `never` added to its body.
    defp never(statements, never) do
      Enum.map(statements, fn
        %IR.Rule{body: body} = rule -> %{rule | body: body ++ [never]}
        %IR.Component{body: body} = component -> %{component | body: never(body, never)}
        statement -> statement
      end)
    end

    # The least program of each fault the property found, held to it
    # by name whatever the generators come to make.
    for name <- Regressions.names() do
      test "the regression #{name} is refused with a code, or accepted and runs" do
        table = Invariants.codes()
        {program, inputs} = Regressions.program(unquote(name))
        shown = fn -> "the regression #{unquote(name)}" end

        Invariants.within(3, shown, fn ->
          case Invariants.refusal(program, table) do
            {:refused, _codes} -> :ok
            :accepted -> Invariants.mutant_runs!(program, inputs, shown)
          end
        end)
      end
    end
  end
end
