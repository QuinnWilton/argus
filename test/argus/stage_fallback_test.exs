defmodule Argus.StageFallbackTest do
  @moduledoc """
  The policy of a stage held to a budget (`Argus.StageFallback`), over solves
  that answer what the test says: which program is tried after which
  answer.
  """

  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Argus.StageFallback

  # A solve that answers by program and keeps the programs it was asked.
  defp solve(answers) do
    fn path, asked ->
      case Map.fetch!(answers, path) do
        {:ok, results} -> {:ok, results, asked ++ [path]}
        unsolved -> unsolved
      end
    end
  end

  describe "points_to/5" do
    test "a relation past its budget, as counted or as the engine stops it, tries the next program" do
      for over <- [
            {:ok, %{"points_to_overflow" => [["var_points_to", "9", "8"]]}},
            {:refused, {:limitsize, "var_points_to", 9, 8}}
          ] do
        answers = %{
          "full" => over,
          "selective" => {:ok, %{"points_to_overflow" => [], "hub_object" => [["hub"]]}}
        }

        log =
          capture_log(fn ->
            assert {:ok, asked, {:selective, ["hub"]}} =
                     StageFallback.points_to(
                       solve(answers),
                       [],
                       "full",
                       "selective",
                       "insensitive"
                     )

            assert List.last(asked) == "selective"
          end)

        assert log =~ "var_points_to reached 9 rows, over 8"
      end
    end

    test "a type's `bound:` passed is no budget: no other program is tried" do
      stop = {:value_limit, "object", 9, 8}
      # Asking for any program but the full one would raise.
      answers = %{"full" => {:refused, stop}}

      assert StageFallback.points_to(solve(answers), [], "full", "selective", "insensitive") ==
               {:error, {:refused, stop}, []}

      log =
        capture_log(fn ->
          assert StageFallback.failed({:refused, stop}) ==
                   {:error, {:points_to, {:refused, stop}}}
        end)

      assert log =~ "more values of the type `object` than its `bound:` of 8"
    end
  end

  describe "values/4" do
    test "a type's `bound:` passed fails the stage by the type's name" do
      stop = {:value_limit, "ident", 3, 2}

      assert StageFallback.values(solve(%{"full" => {:refused, stop}}), [], "full", "unknown") ==
               {:error, {:refused, stop}, []}

      log =
        capture_log(fn ->
          assert StageFallback.values_failed({:refused, stop}) ==
                   {:error, {:values, {:refused, stop}}}
        end)

      assert log =~ "`ident`"
    end
  end
end
