defmodule Argus.Driver.ResultTest do
  @moduledoc """
  A run's failures are told apart once (`Argus.Driver.Result`): each
  analysis that reported nothing either degraded or had no engine on
  this machine, never both and never neither, whatever the reason. The
  frontends decide a build's fate by which, so a reason that fell
  between the two would be a failure nobody reports.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Driver.Result
  alias Argus.Report.Notice

  # What a solve answers when the machine has no engine for the program.
  defp no_engine do
    one_of([
      constant({:flowlog_unavailable, {:rust_missing, "cargo was not found"}}),
      constant({:flowlog_unavailable, {:no_engines, {:rust_missing, "no cargo"}, :disabled}}),
      constant({:build_failed, :tool, "/logs/tool.log", "error: no network"}),
      constant({:build_failed, {:engine, "analyses/mailbox.dl"}, "/logs/b.log", "error: E0001"}),
      constant({:needs_rust, "analyses/races.dl"})
    ])
  end

  # What one answers when the solve itself went wrong.
  defp broken do
    one_of([
      constant(:flowlog_timeout),
      constant(:flowlog_engine_down),
      constant({:flowlog_engine_exit, 1, "/logs/run.log"}),
      constant({:limitsize, "reach", 10, 5}),
      constant({:crashed, "boom"})
    ])
  end

  defp staged(reason) do
    one_of([reason, map(reason, &{:points_to, &1}), map(reason, &{:values, &1})])
  end

  defp outcome do
    one_of([
      constant({:ok, []}),
      map(staged(no_engine()), &{:no_engine, &1}),
      map(staged(broken()), &{:broken, &1})
    ])
  end

  property "an analysis that reported nothing degraded, or had no engine: one of the two" do
    analyses = [:coupling, :ets, :mailbox, :races, :shutdown, :startup]

    check all(outcomes <- fixed_list(Enum.map(analyses, fn _ -> outcome() end))) do
      tagged = Enum.zip(analyses, outcomes)

      located =
        Map.new(tagged, fn
          {analysis, {:ok, _} = ok} -> {analysis, ok}
          {analysis, {_kind, reason}} -> {analysis, {:error, reason}}
        end)

      result = %Result{located: located, notices: [], changed?: false}

      degraded = for %{analysis: analysis} <- Result.degraded(result), do: analysis
      unavailable = Enum.flat_map(Result.engine_unavailable(result), & &1.analyses)

      assert Enum.sort(degraded) == for({analysis, {:broken, _}} <- tagged, do: analysis)
      assert Enum.sort(unavailable) == for({analysis, {:no_engine, _}} <- tagged, do: analysis)

      # One notice for each reason, however many analyses share it, and
      # every reason in words: none falls through to `inspect/1`.
      notices = Notice.from_result(result, Argus.Config.load([]), "/", :warn)
      reasons = for {_analysis, {:no_engine, reason}} <- tagged, uniq: true, do: reason

      assert Enum.count(notices, &(&1.kind == :engine_unavailable)) == length(reasons)
      assert Enum.count(notices, &(&1.kind == :degraded)) == length(degraded)

      for %{kind: :engine_unavailable} = notice <- notices do
        assert notice.severity == :warning
        refute notice.message =~ "{:"
      end
    end
  end

  test "a run without a toolchain says so once, for every analysis" do
    reason = {:rust_missing, "cargo was not found on PATH or in ~/.cargo/bin"}
    result = %Result{located: %{}, notices: [{:engine_unavailable, reason}], changed?: false}

    assert Result.engine_unavailable?(result)
    assert Result.engine_unavailable(result) == [%{analyses: :all, reason: reason}]
    assert Result.degraded(result) == []

    config = Argus.Config.load([])

    assert [%Notice{severity: :warning, message: warned}] =
             Notice.from_result(result, config, "/")

    assert warned =~ "argus ran no analysis"
    assert warned =~ "The build goes on without argus's findings"

    assert [%Notice{severity: :error, message: required}] =
             Notice.from_result(result, %{config | engine: :require}, "/")

    assert required =~ "engine: :require"

    assert [%Notice{severity: :error, message: needed}] =
             Notice.from_result(result, config, "/", :needed)

    refute needed =~ "engine: :require"
    refute needed =~ "build goes on"
  end
end
