defmodule Herbrand.FlowLog.CheckTest do
  @moduledoc """
  `Herbrand.Check` held to FlowLog on the table of cases
  (`Herbrand.Test.CheckCases`): FlowLog's tool accepts exactly the cases
  the check finds no error of FlowLog's in (`Herbrand.Test.Oracle`).
  What the check finds in each case is held in `Herbrand.CheckTest`.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.Test.CheckCases
  alias Herbrand.Test.Oracle

  describe "against FlowLog" do
    @describetag :flowlog
    @describetag :tmp_dir

    test "an error is found in a case if and only if FlowLog refuses it", %{tmp_dir: dir} do
      tool = Oracle.tool()

      disagreements =
        CheckCases.cases()
        |> Task.async_stream(fn {name, _errors, _warnings, source} ->
          program = Parser.parse_string!(CheckCases.base() <> source).program
          path = Path.join(dir, String.replace(name, ~r/\W+/, "_") <> ".dl")
          {name, Oracle.compare(tool, program, path)}
        end)
        |> Enum.flat_map(fn
          {:ok, {_name, :agree}} -> []
          {:ok, disagreement} -> [disagreement]
        end)

      assert disagreements == []
    end
  end
end
