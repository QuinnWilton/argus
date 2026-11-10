defmodule Herbrand.ReferenceCasesTest do
  @moduledoc """
  The hand-written cases of the semantics (`Herbrand.Test.Cases`), held
  three ways: the reference engine gives each case's answer in both of
  its modes; FlowLog's generic engine gives it too, or does what the
  case records where FlowLog is known to differ; and where the
  difference is FlowLog's wrapping arithmetic, the reference asked to
  wrap gives FlowLog's answer.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.Cases
  alias Herbrand.Test.Engines

  defp kase(name), do: Enum.find(Cases.all(), &(&1.name == name))

  for %{name: name} <- Cases.all() do
    describe name do
      @describetag kase: name

      test "the reference engine, semi-naive and naive", %{kase: name} do
        kase = kase(name)
        program = Engines.parse(kase.program)

        assert Engines.reference(program, kase.inputs) == kase.expect
        assert Engines.reference(program, kase.inputs, mode: :naive) == kase.expect
      end

      @tag :flowlog
      @tag :tmp_dir
      test "FlowLog", %{kase: name, tmp_dir: dir} do
        kase = kase(name)
        program = Engines.parse(kase.program)
        # A program FlowLog does not terminate on is given long enough to
        # have solved it many times over.
        opts = if kase.flowlog == :diverges, do: [timeout: 500], else: []
        answer = Engines.flowlog(program, kase.inputs, dir, opts)

        case kase.flowlog do
          :agrees ->
            assert answer == kase.expect

          :rejects ->
            assert {:error, _reason} = answer

          :diverges ->
            assert answer == {:error, :flowlog_timeout}

          {:differs, today, _why} ->
            assert answer == today
            assert answer != kase.expect
        end

        if kase.wrap do
          assert Engines.reference(program, kase.inputs, overflow: :wrap) == answer
        end
      end
    end
  end

  test "every case names its section and what it exercises, and no two share a name" do
    for kase <- Cases.all() do
      assert is_atom(kase.section)
      assert is_list(kase.features)

      assert match?({:ok, %{}}, kase.expect) or match?({:limit, _, _}, kase.expect) or
               match?({:error, _}, kase.expect)
    end

    names = Enum.map(Cases.all(), & &1.name)
    assert names == Enum.uniq(names)
  end
end
