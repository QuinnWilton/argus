defmodule Argus.Extractors.ReplyTest do
  use ExUnit.Case, async: true

  alias Argus.Extractors.Reply
  alias Argus.Test.Fixtures.Reply, as: R

  defp extract(mod) do
    {:ok, data} = BeamSpy.BeamFile.disassemble(to_string(:code.which(mod)))
    Reply.extract(data)
  end

  test "using from in or after the tuple construction fulfills the reply contract" do
    for mod <- [R.KeepsFromAsState, R.BuildsBeforeReply, R.BuildsBeforeHandoff] do
      facts = extract(mod)

      assert Enum.any?(facts[:callback_return], fn [_, _, callback, tag] ->
               callback == "handle_call" and tag == ":noreply"
             end)

      assert Map.get(facts, :callback_drops_from, []) == []
    end
  end

  test "unrelated work after building the tuple does not keep from" do
    assert [[_id, _func]] = extract(R.BuildsBeforeUnrelatedWork)[:callback_drops_from]
  end

  describe "callback_stop_reason" do
    test "a literal atom and a {:shutdown, term} literal are recorded; a computed reason is not" do
      facts = extract(R.StopsNormally)

      reasons =
        facts[:callback_stop_reason]
        |> Enum.map(fn [_id, func, reason] -> {func, reason} end)
        |> Enum.sort()

      assert reasons == [
               {"Argus.Test.Fixtures.Reply.StopsNormally:handle_call/3", ":normal"},
               {"Argus.Test.Fixtures.Reply.StopsNormally:handle_cast/2", ":shutdown"}
             ]
    end
  end

  describe "callback_return_opaque" do
    alias Argus.Test.Fixtures.Kinds.HandsOffOrAnswers, as: H

    defp opaque(mod) do
      for [id, func, callback] <- Map.get(extract(mod), :callback_return_opaque, []) do
        assert String.starts_with?(id, func <> "#")
        {func, callback}
      end
      |> Enum.uniq()
    end

    test "a fun's answer and a term read from the state are returns of no known tag" do
      assert opaque(H.TailCallsHandedFun) == [
               {inspect(H.TailCallsHandedFun) <> ":handle_call/3", "handle_call"}
             ]

      assert opaque(H.TailReadsField) == [
               {inspect(H.TailReadsField) <> ":handle_call/3", "handle_call"}
             ]
    end

    test "a tuple built with a literal tag is not, and neither is a tail call" do
      # Every return of each is a literal `{:noreply, _}`, `{:ok, _}` or
      # `{:reply, _, _}`, or is left to a tail call.
      for mod <- [H.DefersAll, H.TailCallsModule, H.TailCallsHandedModule, R.StopsNormally] do
        assert opaque(mod) == []
      end
    end
  end

  describe "callback_timeout" do
    test "integer timeouts are recorded in every position; :hibernate and {:continue, _} are not" do
      facts = extract(R.TimesOut)

      timeouts =
        facts[:callback_timeout]
        |> Enum.map(fn [_id, _func, callback, ms] -> {callback, ms} end)
        |> Enum.sort()

      assert timeouts == [{"handle_call", "10"}, {"handle_info", "5000"}, {"init", "0"}]
    end

    test "a return folded into one literal still yields its tag" do
      facts = extract(R.TimesOut)

      assert Enum.any?(facts[:callback_return], fn [_id, func, "init", ":ok"] ->
               String.ends_with?(func, "TimesOut:init/1")
             end)
    end
  end
end
