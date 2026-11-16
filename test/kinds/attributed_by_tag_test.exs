defmodule Argus.Kinds.AttributedByTagTest.Waits do
  @moduledoc "The hops of a call chain that rest on a request's tag, and who reaches one."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Blocking

  output handler_inferred
  output reaches_tag_dependency
end

defmodule Argus.Kinds.AttributedByTagTest.Starts do
  @moduledoc "The servers an `init/1` waits on, on every path through it."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Startup

  output unconditional_sync_call_in_init
end

defmodule Argus.Kinds.AttributedByTagTest do
  @moduledoc """
  A call to a pid the code does not name is put down to the one server
  with a clause for its request. A `handle_call/3` that reaches such a
  call on its own stack waits on that server by inference, at the call
  that leads there or at no site where a closure makes it; one that
  awaits a task reaches it too, and one whose task is detached does not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.AttributedByTag, as: Fixture

  setup_all do
    modules = nested(Fixture)
    %{waits: rows(modules, __MODULE__.Waits), starts: rows(modules, __MODULE__.Starts)}
  end

  @store inspect(Fixture.Store)

  # The inferred hops out of `module`'s handle_call/3: where, and to whom.
  defp inferred(rows, module) do
    handler = func(module, :handle_call, 3)
    for [^handler, site, to] <- Map.fetch!(rows, "handler_inferred"), do: {site, to}
  end

  # Whether `module`'s handle_call/3 reaches a call attributed by its tag.
  defp reaches?(rows, module) do
    [func(module, :handle_call, 3), @store] in Map.fetch!(rows, "reaches_tag_dependency")
  end

  test "through a helper, the hop is at the handler's call to it", %{waits: rows} do
    assert [{{:at, site}, @store}] = inferred(rows, Fixture.ThroughHelper)
    assert String.starts_with?(site, func(Fixture.ThroughHelper, :handle_call, 3) <> "#")
  end

  test "through a closure run in place, the hop has no site", %{waits: rows} do
    assert inferred(rows, Fixture.ThroughClosure) == [{{:nowhere}, @store}]
  end

  test "through a closure that builds the request from its own argument, the same",
       %{waits: rows} do
    assert inferred(rows, Fixture.ThroughElementClosure) == [{{:nowhere}, @store}]
  end

  test "through a helper that takes the key before the pid, as through one that takes it after",
       %{waits: rows} do
    assert [{{:at, site}, @store}] = inferred(rows, Fixture.ThroughHelperKeyFirst)
    assert String.starts_with?(site, func(Fixture.ThroughHelperKeyFirst, :handle_call, 3) <> "#")
  end

  test "through a helper that asks one of two requests, by the one the store has a clause for",
       %{waits: rows} do
    assert [{{:at, _site}, @store}] = inferred(rows, Fixture.ThroughHelperOnTwoPaths)
  end

  test "through a task it awaits, the handler reaches the call", %{waits: rows} do
    assert reaches?(rows, Fixture.ThroughAwaitedTask)
  end

  test "through a task it does not await, it does not", %{waits: rows} do
    refute reaches?(rows, Fixture.ThroughDetachedTask)
  end

  test "a request no server has a clause for names none", %{waits: rows} do
    assert inferred(rows, Fixture.AsksAnotherTag) == []
    refute reaches?(rows, Fixture.AsksAnotherTag)
  end

  test "asked in init/1, the server is one init waits on", %{starts: rows} do
    assert [inspect(Fixture.AsksInInit), @store] in Map.fetch!(
             rows,
             "unconditional_sync_call_in_init"
           )
  end
end
