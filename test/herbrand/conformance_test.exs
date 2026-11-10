defmodule Herbrand.ConformanceTest do
  @moduledoc """
  The conformance suite as a library (`Herbrand.Conformance`): its cases
  are well formed, they cover the semantics sentence for sentence, and a
  pin holds an engine as strictly as an expectation does.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Conformance
  alias Herbrand.Conformance.Case

  @semantics Path.expand("../../docs/herbrand/semantics.md", __DIR__)
  @external_resource @semantics

  # The ids the semantics give their sentences: `<a id="..."></a>`.
  defp ids do
    for [_tag, id] <- Regex.scan(~r/<a id="([^"]+)"><\/a>/, File.read!(@semantics)), do: id
  end

  describe "the cases" do
    test "are well formed, and no two share a name" do
      for %Case{} = kase <- Conformance.cases() do
        assert is_binary(kase.name)
        assert kase.rules != [] and Enum.all?(kase.rules, &is_binary/1), kase.name
        assert Enum.all?(kase.features, &is_atom/1), kase.name
        assert %Herbrand.IR.Program{} = Conformance.program(kase)

        assert match?({:ok, %{}}, kase.expect) or match?({:limit, _, _}, kase.expect) or
                 match?({:refused, _}, kase.expect) or match?({:rejected, "H" <> _}, kase.expect),
               kase.name

        for {engine, pin} <- kase.pins do
          assert is_atom(engine)
          assert is_binary(pin.why) and pin.why != ""
          assert pin.answer != kase.expect, kase.name
        end
      end

      names = Enum.map(Conformance.cases(), & &1.name)
      assert names == Enum.uniq(names)
      assert Conformance.fetch!(hd(names)).name == hd(names)
      assert_raise ArgumentError, fn -> Conformance.fetch!("no such case") end
    end

    test "are chosen by the features an engine holds" do
      assert Conformance.cases(:all) == Conformance.cases()
      assert Conformance.cases(Conformance.features()) == Conformance.cases()

      plain = Conformance.cases([:recursion, :negation])
      assert plain != []
      assert Enum.all?(plain, &(&1.features -- [:recursion, :negation] == []))
      assert length(plain) < length(Conformance.cases())
    end
  end

  describe "the semantics" do
    test "give every sentence an engine is held to an id of its own" do
      ids = ids()
      assert ids != []
      assert ids == Enum.uniq(ids)
    end

    test "have a case for every such sentence" do
      assert ids() -- Conformance.rules() == []
    end

    test "hold every sentence a case names" do
      assert Conformance.rules() -- ids() == []
    end
  end

  describe "judge/3" do
    @reach """
    .decl edge(x: symbol, y: symbol) mutable
    .input edge
    .decl reach(x: symbol, y: symbol)
    .output reach
    reach(x, y) :- edge(x, y).
    reach(x, z) :- reach(x, y), edge(y, z).
    """

    defp kase(fields) do
      struct!(
        %Case{
          name: "a case of this test",
          rules: ["model.rounds"],
          features: [:recursion],
          program: @reach,
          inputs: %{"edge" => [["a", "b"], ["b", "c"]]},
          expect: {:ok, %{"reach" => [["a", "b"], ["a", "c"], ["b", "c"]]}}
        },
        fields
      )
    end

    defp reference(program, inputs, _kase), do: Conformance.reference(program, inputs)
    defp wrong(_program, _inputs, _kase), do: {:ok, %{"reach" => [["a", "b"]]}}

    test "an engine conforms by giving the semantics' answer" do
      assert Conformance.judge(kase([]), :engine, &reference/3) == :ok
      assert {:error, why} = Conformance.judge(kase([]), :engine, &wrong/3)
      assert why =~ "expected" and why =~ "the engine answers"
    end

    test "a pinned engine conforms by giving its pinned answer, and nothing else" do
      pinned =
        kase(pins: %{engine: %{answer: wrong(nil, nil, nil), why: "a defect", reference: []}})

      assert Conformance.judge(pinned, :engine, &wrong/3) == :ok
      # Another engine is not pinned, and is held to the semantics.
      assert Conformance.judge(pinned, :other, &reference/3) == :ok
      assert {:error, _why} = Conformance.judge(pinned, :other, &wrong/3)

      # The engine fixed: its pin fails until it is removed.
      assert {:error, why} = Conformance.judge(pinned, :engine, &reference/3)
      assert why =~ "remove its pin" and why =~ "a defect"

      # A third answer is neither.
      assert {:error, why} =
               Conformance.judge(pinned, :engine, fn _, _, _ -> {:ok, %{"reach" => []}} end)

      assert why =~ "is pinned to"
    end

    test "a pin the reference engine can imitate is held to it" do
      overflow =
        kase(
          program: """
          .decl n(x: number) mutable
          .input n
          .decl up(x: number, y: number)
          .output up
          up(x, x + 1) :- n(x).
          """,
          inputs: %{"n" => [[2_147_483_647]]},
          expect: {:ok, %{"up" => []}}
        )

      wraps = {:ok, %{"up" => [[2_147_483_647, -2_147_483_648]]}}
      pin = %{answer: wraps, why: "wraps", reference: [overflow: :wrap]}
      pinned = %{overflow | pins: %{engine: pin}}

      assert Conformance.judge(pinned, :engine, fn _, _, _ -> wraps end) == :ok

      unlike = {:ok, %{"up" => [[2_147_483_647, 0]]}}
      pinned = %{overflow | pins: %{engine: %{pin | answer: unlike}}}
      assert {:error, why} = Conformance.judge(pinned, :engine, fn _, _, _ -> unlike end)
      assert why =~ "the reference engine asked with"
    end

    test "a refusal conforms to a refusal, whatever the engine says" do
      refused = kase(inputs: %{"edge" => [["a"]]}, expect: {:refused, :bad_input})

      assert Conformance.judge(refused, :engine, &reference/3) == :ok
      assert Conformance.judge(refused, :engine, fn _, _, _ -> {:refused, "bad row"} end) == :ok
      assert {:error, _why} = Conformance.judge(refused, :engine, &wrong/3)

      pinned = %{refused | expect: kase([]).expect, inputs: kase([]).inputs}
      pinned = %{pinned | pins: %{engine: %{answer: :refuses, why: "fails", reference: []}}}
      assert Conformance.judge(pinned, :engine, fn _, _, _ -> {:refused, "internal"} end) == :ok
    end

    test "a program the checker refuses is judged by the checker, and no engine is asked" do
      rejected =
        kase(
          program: String.replace(@reach, "edge(y, z).", "edge(y, z), !reach(z, x)."),
          expect: {:rejected, "H040"}
        )

      never = fn _, _, _ -> flunk("the engine is asked") end
      assert Conformance.judge(rejected, :engine, never) == :ok

      assert {:error, why} =
               Conformance.judge(%{rejected | expect: {:rejected, "H041"}}, :engine, never)

      assert why =~ "does not refuse the program with H041"

      assert {:error, why} = Conformance.judge(kase(program: rejected.program), :engine, never)
      assert why =~ "the checker refuses the program"

      # A pinned engine is run, to hold the pin.
      pinned = %{rejected | pins: %{engine: %{answer: :diverges, why: "loops", reference: []}}}
      assert Conformance.judge(pinned, :engine, fn _, _, _ -> :diverges end) == :ok
      assert {:error, _why} = Conformance.judge(pinned, :engine, &wrong/3)
    end
  end
end
