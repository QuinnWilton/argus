defmodule Argus.Rules.HubReplyTest do
  @moduledoc """
  The hub pass's three rules for what a call's reply holds, which read
  the server's handle_call/3 through `callback_function` and fire on no
  saved fact set: each on the reference engine, with a handle_call of
  another arity beside the callback, which the rules must pass over.

  The program is the selective points-to stage with the relations the
  rules read beside the callback given rows directly, from inputs of
  the test's own.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Idioms

  defmodule Seeded do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.PointsToSelective

    relation given_call(id: instr_id, func: func_id, process: object, mod: module_name),
      mode: :mutable

    input given_call

    relation given_return(func: func_id, tag: symbol, field: symbol, object: object),
      mode: :mutable

    input given_return

    rule field_insensitive_call_site_target(id: id, func: f, api_kind: "call", process: p) do
      given_call(id: id, func: f, process: p)
    end

    rule server_process(p, {:mod, m}), do: given_call(process: p, mod: m)

    # What a handler returns: under or below the reply's payload, or
    # somewhere unknown.
    rule field_insensitive_return_all(h, {t, {sel, "tuple", ":reply", "3"}}, x) do
      given_return(func: h, tag: t, field: sel, object: x)
      t != "deep"
    end

    rule field_insensitive_return_all(h, {"deep", {"", "", "", ""}}, x) do
      given_return(func: h, tag: "deep", object: x)
    end

    relation reply_holds(func: func_id, call: symbol, reach: symbol, object: object)

    rule reply_holds(func: f, call: id, reach: t, object: x) do
      field_insensitive_points_to(func: f, source: {:reply, id}, reach: {t, _}, object: x)
    end

    output reply_holds
  end

  defp def_row(mod, name, arity),
    do: [func: "#{mod}:#{name}/#{arity}", mod: mod, name: name, arity: arity, exported: 1]

  test "a reply holds what handle_call/3 returns in the payload, deeper, or somewhere unknown" do
    rows =
      Idioms.solve(Seeded, %{
        "function_def" => [
          def_row("Srv", "handle_call", 3),
          def_row("Odd", "handle_call", 2)
        ],
        "given_call" => [
          [id: "C:ask/0#1", func: "C:ask/0", process: {:started, "server", "Srv"}, mod: "Srv"],
          [id: "C:ask/0#2", func: "C:ask/0", process: {:started, "server", "Odd"}, mod: "Odd"]
        ],
        "given_return" => [
          [func: "Srv:handle_call/3", tag: "under", field: "{1}", object: {:alloc, "payload"}],
          [func: "Srv:handle_call/3", tag: "below", field: "{1}", object: {:alloc, "inside"}],
          [func: "Srv:handle_call/3", tag: "deep", field: "", object: {:alloc, "somewhere"}],
          # Under the reply tuple's other fields: not what the caller is answered.
          [func: "Srv:handle_call/3", tag: "under", field: "{2}", object: {:alloc, "state"}],
          # A function of the handler's name and another arity is no callback.
          [func: "Odd:handle_call/2", tag: "under", field: "{1}", object: {:alloc, "never"}]
        ]
      })

    assert rows["reply_holds"] == [
             ["C:ask/0", "C:ask/0#1", "deep", "inside"],
             ["C:ask/0", "C:ask/0#1", "deep", "somewhere"],
             ["C:ask/0", "C:ask/0#1", "top", "payload"]
           ]
  end
end
