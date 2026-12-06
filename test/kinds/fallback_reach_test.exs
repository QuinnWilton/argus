defmodule Argus.Kinds.FallbackReachTest.Full do
  @moduledoc "The full points-to stage, with the process each synchronous call is resolved to."
  use Herbrand.Rules

  include Argus.Rules.PointsTo

  relation asks(func: func_id, process: object)
  output asks
  relation approximated(process: object)
  output approximated

  rule asks(f, p), do: process_call(func: f, api_kind: "call", process: p)
  rule approximated(p), do: approximated_process(p)
end

defmodule Argus.Kinds.FallbackReachTest.Selective do
  @moduledoc "The same of the selective stage, which a program past the full stage's budget runs."
  use Herbrand.Rules

  include Argus.Rules.PointsToSelective

  relation asks(func: func_id, process: object)
  output asks
  relation approximated(process: object)
  output approximated

  rule asks(f, p), do: process_call(func: f, api_kind: "call", process: p)
  rule approximated(p), do: approximated_process(p)
end

defmodule Argus.Kinds.FallbackReachTest.FieldInsensitive do
  @moduledoc "The same of the field-insensitive stage, which runs past the selective one's budget."
  use Herbrand.Rules

  include Argus.Rules.PointsToFieldInsensitive

  relation asks(func: func_id, process: object)
  output asks
  relation approximated(process: object)
  output approximated

  rule asks(f, p), do: process_call(func: f, api_kind: "call", process: p)
  rule approximated(p), do: approximated_process(p)
end

defmodule Argus.Kinds.FallbackReachTest do
  @moduledoc """
  The points-to stage's fallbacks on a small program: each stage is
  solved over the same fixture, whatever its budget would have chosen.
  A pid that reaches its call through a map's key, a function that
  answers its argument, a closure's captured term or a helper is the
  call's target in all three. A call handed a term that only holds the
  pid has a target in the field-insensitive stage alone, which says so
  by naming the process approximated. A server whose state is a start's
  own `{:ok, pid}` asks that process in all three. No stage makes a target of a
  server whose pid goes nowhere.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.FallbackReach, as: Fixture

  @stages [full: __MODULE__.Full, selective: __MODULE__.Selective] ++
            [field_insensitive: __MODULE__.FieldInsensitive]

  # The modules whose call every stage resolves, with the function the call is in.
  @exact [
    {Fixture.KeptBarePid, "run/0"},
    {Fixture.KeyedByPid, "-run/1-fun-0-/2"},
    {Fixture.PassedThrough, "run/0"},
    {Fixture.CapturedField, "-run/0-fun-0-/1"},
    {Fixture.CapturedNested, "-run/0-fun-0-/1"},
    {Fixture.CapturedForHelper, "-run/0-fun-0-/1"},
    {Fixture.ListOrMap, "first/1"}
  ]

  # The modules whose call is handed a term that holds the pid.
  @holding [Fixture.HandsThePair, Fixture.HandsAnEntry]

  setup_all do
    modules = nested(Fixture)
    Map.new(@stages, fn {stage, rules} -> {stage, rows(modules, rules)} end)
  end

  # The servers a module's calls are resolved to: each must be one the
  # module's own run function starts.
  defp targets(rows, module) do
    for [asker, "start " <> start] <- rows_of(rows, "asks", module) do
      assert start =~ ~r/^#{Regex.escape(inspect(module))}:run\/\d#\d+$/
      String.replace_prefix(asker, inspect(module) <> ":", "")
    end
  end

  for {stage, _rules} <- @stages do
    test "the #{stage} stage resolves a pid that reaches its call exactly", ctx do
      for {module, asker} <- @exact do
        assert targets(ctx[unquote(stage)], module) == [asker], "#{inspect(module)}"
      end
    end

    test "the #{stage} stage makes no target of a server whose pid goes nowhere", ctx do
      assert targets(ctx[unquote(stage)], Fixture.NeverHanded) == []
    end
  end

  # A start's own `{:ok, pid}` that init/1 answers is the server's state:
  # each stage reads the state's slot of that tuple by its shape, the
  # field-insensitive one as the others do.
  for {stage, _rules} <- @stages do
    test "the #{stage} stage finds a state that is a start's own {:ok, pid}", ctx do
      module = Fixture.StateIsAStart

      assert [[asker, "start " <> start]] = rows_of(ctx[unquote(stage)], "asks", module)
      assert asker == func(module, :handle_call, 3)
      assert String.starts_with?(start, func(module, :init, 1) <> "#")
    end

    test "the #{stage} stage finds none where init/1 answers its argument", ctx do
      assert rows_of(ctx[unquote(stage)], "asks", Fixture.StateIsItsArgument) == []
    end
  end

  test "a call handed a term that holds the pid has a target only field-insensitively", ctx do
    for module <- @holding do
      assert targets(ctx.full, module) == []
      assert targets(ctx.selective, module) == []
      assert [_closure] = targets(ctx.field_insensitive, module)
    end
  end

  test "the selective stage writes what the full one does, and neither approximates", ctx do
    assert Enum.sort(ctx.selective["asks"]) == Enum.sort(ctx.full["asks"])
    assert ctx.full["approximated"] == []
    assert ctx.selective["approximated"] == []
  end

  test "the field-insensitive stage loses no target, and names what it approximated", ctx do
    assert ctx.full["asks"] -- ctx.field_insensitive["asks"] == []

    approximated = MapSet.new(ctx.field_insensitive["approximated"], fn [process] -> process end)

    for [_asker, process] <- ctx.field_insensitive["asks"] do
      assert process in approximated
    end
  end
end
