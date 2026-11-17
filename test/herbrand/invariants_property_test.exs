defmodule Herbrand.InvariantsPropertyTest do
  @moduledoc """
  What holds of every program, stated as properties over generated
  programs of every family (`Herbrand.Test.Invariants`): none names a
  row, a text or a count.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Reference
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Demanded
  alias Herbrand.Test.GenerateSealed
  alias Herbrand.Test.Invariants
  alias Herbrand.Test.KnownFailures
  alias Herbrand.Test.Mutate
  alias Herbrand.Test.Property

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

  describe "sealed and closed types" do
    property "a forging rule is refused, and an accepted program holds only what it was given" do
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
            {:ok, rows} = Invariants.solved!(program, inputs, shown)

            # A name is an input's, a fact's or the maker's.
            names =
              GenerateSealed.held(program, inputs, :sealed) ++
                GenerateSealed.stated(program, :sealed) ++
                GenerateSealed.held(program, Map.take(rows, ["made"]), :sealed)

            assert GenerateSealed.held(program, rows, :sealed) -- names == [], shown.()

            # A kind is a member or an input's, unless a rule the checker
            # allows opens the type with a cast or a computation.
            if :open not in kept do
              kinds = GenerateSealed.members() ++ GenerateSealed.held(program, inputs, :closed)
              assert GenerateSealed.held(program, rows, :closed) -- kinds == [], shown.()
            end

            Invariants.runs!(program, inputs, shown)
        end
      end
    end

    test "the generated programs are refused and accepted, and open the closed type" do
      programs = Enum.take(GenerateSealed.program(), 400)
      count = fn sort -> Enum.count(programs, &(sort in &1.kept)) end

      # Each is some of the programs, by margins no run of the
      # generator comes near.
      assert count.(:forge) > 0
      assert count.(:open) > 0
      assert Enum.count(programs, &(&1.kept == [:out])) > 200
      assert Enum.any?(GenerateSealed.menu(), &match?({:forge, _}, &1))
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

        with {:ok, what, mutant} <- mutated,
             nil <- Invariants.excepted(mutant, kind) do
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

    # A fault that is fixed leaves its exception behind unless something
    # says so: the least program of each is accepted and does not run,
    # and one that runs, or is refused, fails here.
    test "each known failure still fails, and is taken out when it does not" do
      table = Invariants.codes()

      for exception <- Invariants.exceptions() do
        {program, inputs} = KnownFailures.program(exception.name)
        assert exception.is?.(program), "#{exception.name} is not the exception it pins"

        assert Invariants.fails?(program, inputs, table),
               "#{exception.name} fails no more (#{exception.why}): take it out of " <>
                 "`Herbrand.Test.Invariants.exceptions/0` and `Herbrand.Test.KnownFailures`"
      end
    end
  end
end
