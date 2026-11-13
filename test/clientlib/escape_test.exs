defmodule Argus.Clientlib.EscapeTest do
  @moduledoc """
  clientlib/escape.dl's `Escape`: whether a raise leaves the function a
  rule reasons about, asked of the raising site, the calls on a path
  down to it and the calls into the function, never of a handler
  elsewhere in the function.
  """
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Pipeline
  alias Argus.Test.Fixtures.Escape

  @modules [
    Escape.Bare,
    Escape.Rescued,
    Escape.RescuesEveryError,
    Escape.UnrelatedRescue,
    Escape.WrongClass,
    Escape.CatchesExit,
    Escape.Reraises,
    Escape.HelperRescue,
    Escape.HelperUnguarded,
    Escape.CallerRescues,
    Escape.OneCallerUnguarded,
    Escape.ClosureInTry,
    Escape.ClosureOutsideTry,
    Escape.WrapperRescues,
    Escape.WrapperReraises,
    Escape.ErpcCaught,
    Escape.ErpcCaughtAsExit
  ]

  defmodule Rules do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Clientlib.Imports
    include Argus.Rules.Clientlib.Otp
    include Argus.Rules.Clientlib.Escape

    instance escape = Escape

    relation raise_site(site: instr_id, func: func_id, raise: symbol)

    rule raise_site(s, g, "badarg"),
      do: remote_call(id: s, caller: g, mod: ":ets", func: "update_counter", arity: 3)

    rule raise_site(s, g, "erpc"),
      do: remote_call(id: s, caller: g, mod: ":erpc", func: "call", arity: 4)

    rule escape.asked(site: s, site_func: g, func: f, raise: r) do
      raise_site(s, g, r)
      function_def(func: f, mod: m, name: "root")
      enclosing_function(g, o)
      function_def(func: o, mod: m)
    end

    relation escapes(mod: symbol, raise: symbol)
    output escapes

    rule escapes(m, r) do
      escape.escapes(func: f, raise: r)
      function_def(func: f, mod: m)
    end

    relation asked(mod: symbol, raise: symbol)
    output asked

    rule asked(m, r) do
      escape.asked(func: f, raise: r)
      function_def(func: f, mod: m)
    end
  end

  setup_all do
    tmp_dir = Path.join(System.tmp_dir!(), "escape_test_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(tmp_dir) end)

    facts_dir = Path.join(tmp_dir, "facts")

    extractors =
      Enum.uniq(Argus.Analyses.Failure.extractors() ++ Argus.Analyses.Races.extractors())

    {:ok, _} = Pipeline.run(@modules, facts_dir, extractors: extractors)
    # imports.dl reads the staged call graph and processes.
    Argus.Test.Stages.derive!(facts_dir)
    {:ok, results} = Argus.FlowLog.solve(Herbrand.Link.link!(Rules), {:facts, facts_dir})

    short = fn m -> m |> String.split(".") |> List.last() end
    rows = fn name -> MapSet.new(results[name], fn [m, r] -> {short.(m), r} end) end
    %{escapes: rows.("escapes"), asked: rows.("asked")}
  end

  defp escapes?(ctx, mod, raise \\ "badarg") do
    assert {mod, raise} in ctx.asked, "#{mod} asks nothing about #{raise}"
    {mod, raise} in ctx.escapes
  end

  describe "a handler around the raising call" do
    test "no handler: the raise escapes", ctx do
      assert escapes?(ctx, "Bare")
    end

    test "a rescue of the raise takes it", ctx do
      refute escapes?(ctx, "Rescued")
    end

    test "a rescue of every error takes it", ctx do
      refute escapes?(ctx, "RescuesEveryError")
    end

    test "a rescue around other code in the function takes nothing of it", ctx do
      assert escapes?(ctx, "UnrelatedRescue")
    end

    test "a rescue of another exception takes nothing of it", ctx do
      assert escapes?(ctx, "WrongClass")
    end

    test "a catch of another class takes nothing of it", ctx do
      assert escapes?(ctx, "CatchesExit")
    end

    test "a rescue that re-raises takes nothing of it", ctx do
      assert escapes?(ctx, "Reraises")
    end
  end

  describe "a handler on the path down" do
    test "a rescue around the call into the helper takes it", ctx do
      refute escapes?(ctx, "HelperRescue")
    end

    test "a rescue elsewhere, the helper called outside it", ctx do
      assert escapes?(ctx, "HelperUnguarded")
    end

    test "a rescue around the call a closure is handed to takes it", ctx do
      refute escapes?(ctx, "ClosureInTry")
    end

    test "a closure handed to a call outside the rescue", ctx do
      assert escapes?(ctx, "ClosureOutsideTry")
    end

    test "a closure handed to a function that runs it under a rescue", ctx do
      refute escapes?(ctx, "WrapperRescues")
    end

    test "a closure handed to a function whose rescue raises again", ctx do
      assert escapes?(ctx, "WrapperReraises")
    end
  end

  describe "the callers" do
    test "every call to a private function inside a rescue takes it", ctx do
      refute escapes?(ctx, "CallerRescues")
    end

    test "one unguarded caller keeps it escaping", ctx do
      assert escapes?(ctx, "OneCallerUnguarded")
    end
  end

  describe "other raises" do
    test "a catch of the :erpc error takes an erpc raise", ctx do
      refute escapes?(ctx, "ErpcCaught", "erpc")
    end

    test "a catch of exits takes nothing of an erpc raise", ctx do
      assert escapes?(ctx, "ErpcCaughtAsExit", "erpc")
    end
  end
end
