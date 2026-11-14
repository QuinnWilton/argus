defmodule Argus.Rules.MailboxReplyTest do
  @moduledoc """
  Two rules of `reply_taken` that read a module's handle_info/2 through
  `callback_function` and fire on no saved fact set: each on the
  reference engine, with a handle_info of another arity beside the
  callback, which the rules must pass over.

  The program is the mailbox analysis with the relations the rules read
  beside the callback given rows directly, from inputs of the test's
  own.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Idioms

  defmodule Seeded do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Analyses.Mailbox

    relation given_task(func: func_id, start: instr_id), mode: :mutable
    input given_task
    relation given_collects(func: func_id), mode: :mutable
    input given_collects
    relation given_runs_in(mod: symbol, func: func_id), mode: :mutable
    input given_runs_in
    relation given_takes(handler: func_id), mode: :mutable
    input given_takes

    rule starts_linked_task(f, id), do: given_task(f, id)
    rule collects_a_task(h), do: given_collects(h)
    rule task_runs_in(m, f), do: given_runs_in(m, f)
    rule takes_task_reply(h), do: given_takes(h)

    output reply_taken
  end

  defp def_row(mod, name, arity),
    do: [func: "#{mod}:#{name}/#{arity}", mod: mod, name: name, arity: arity, exported: 1]

  test "a task's reply is taken by the handle_info/2 of the module that starts it, or that it runs in" do
    rows =
      Idioms.solve(Seeded, %{
        "function_def" => [
          def_row("Own", "start", 0),
          def_row("Own", "handle_info", 2),
          def_row("Odd", "start", 0),
          def_row("Odd", "handle_info", 3),
          def_row("Lib", "run", 0),
          def_row("Host", "handle_info", 2)
        ],
        "given_task" => [
          [func: "Own:start/0", start: "Own:start/0#1"],
          [func: "Odd:start/0", start: "Odd:start/0#1"],
          [func: "Lib:run/0", start: "Lib:run/0#1"]
        ],
        # Own's handler awaits a task; so does Odd's function of the
        # handler's name and another arity, which is no callback.
        "given_collects" => [[func: "Own:handle_info/2"], [func: "Odd:handle_info/3"]],
        # Lib's start runs in Host's process, whose handler takes replies.
        "given_runs_in" => [[mod: "Host", func: "Lib:run/0"]],
        "given_takes" => [[handler: "Host:handle_info/2"]]
      })

    assert rows["reply_taken"] == [["Lib:run/0"], ["Own:start/0"]]
  end
end
