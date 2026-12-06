defmodule Argus.Analyses.MailboxApproximatedTest do
  @moduledoc """
  A target the selective points-to stage resolves field-insensitively
  (`approximated_process`) is a process the target's variable reaches anywhere
  in the program: one a send or a call may reach, not one it does. The
  mailbox analysis reports a message such a target is sent only when
  every process the site may reach is a server of one module: a send
  or a cast to one of two modules' servers is reported for neither, and
  a send or a cast a server makes to itself by its name still is.

  The field-insensitive resolution is forced by a copy of the rules
  whose full stage is the field-insensitive one
  (`points_to_mode("field_insensitive")`), over the same fixtures the full
  stage resolves.
  """
  # Not async: the copy of the rules is argus's own for the test's length
  # (`:dl_root`, application-wide).
  use ExUnit.Case, async: false
  @moduletag :flowlog
  @moduletag :tmp_dir
  # The copy's engine is built once per version of the rules.
  @moduletag timeout: 1_800_000

  alias Argus.Test.Fixtures.MailboxApproximated, as: C
  alias Argus.Test.Rows

  @modules [C.Left, C.Right, C.Sender, C.Self, C.SendsSelf, C.CastsEither, C.Spawner]

  defp analyze do
    assert {:ok, r} = Argus.analyze(@modules, :mailbox)
    r
  end

  defp field_insensitive(tmp, fun) do
    root = Path.join(tmp, "dl")
    File.cp_r!(Argus.RuleTree.root(), root)

    # Each of the stage's programs states its mode, one fact: the copy
    # has each say it is the field-insensitive one.
    for program <- ~w(points_to.dl points_to_selective.dl points_to_field_insensitive.dl) do
      path = Path.join(root, program)
      text = File.read!(path)
      stated = ~r/^points_to_mode\("\w+"\)\.$/m
      assert [_one] = Regex.scan(stated, text)

      File.write!(path, Regex.replace(stated, text, ~s|points_to_mode("field_insensitive").|))
    end

    Application.put_env(:argus_beam, :dl_root, root)

    try do
      fun.()
    after
      Application.delete_env(:argus_beam, :dl_root)
    end
  end

  defp unhandled(r), do: Rows.where(r, :mailbox, "unhandled_info", [])
  defp own(r), do: Rows.where(r, :mailbox, "reply_defect", kind: ["unhandled_cast"])

  defp unreceived(r) do
    for row <- Rows.where(r, :mailbox, "unreceived_message", []),
        do: {Enum.at(row, 1), Enum.at(row, 3)}
  end

  defp sent_to_right?(rows), do: sent_to?(rows, C.Right)
  defp sent_to?(rows, module), do: Enum.any?(rows, &(Enum.at(&1, 5) == inspect(module)))

  # The modules whose own unhandled cast is reported.
  defp own_modules(r), do: r |> own() |> Enum.map(&hd/1) |> Enum.sort()

  test "resolved field-sensitively, a send to one of two servers is checked against each", %{} do
    r = analyze()

    assert sent_to_right?(unhandled(r))
    assert sent_to?(unhandled(r), C.SendsSelf)
    assert own_modules(r) == [inspect(C.CastsEither), inspect(C.Self)]
  end

  test "resolved field-insensitively, it is checked against neither; one to itself still is",
       %{tmp_dir: tmp} do
    field_insensitive(tmp, fn ->
      r = analyze()

      refute sent_to_right?(unhandled(r))
      # A send to its own name is every target a server of one module.
      assert sent_to?(unhandled(r), C.SendsSelf)
      # A cast to a server of its own or of another module is neither's.
      assert own_modules(r) == [inspect(C.Self)]
    end)
  end

  test "a send to a spawned loop is checked against it only when every target is that loop",
       %{tmp_dir: tmp} do
    run = inspect(C.Spawner) <> ":run/1"
    poke = inspect(C.Spawner) <> ":poke/0"

    sent = unreceived(analyze())
    assert Enum.any?(sent, &match?({^run, {:atom, ":job"}}, &1))
    assert Enum.any?(sent, &match?({^poke, {:atom, ":no"}}, &1))

    field_insensitive(tmp, fn ->
      sent = unreceived(analyze())
      refute Enum.any?(sent, &match?({^run, _}, &1))
      assert Enum.any?(sent, &match?({^poke, {:atom, ":no"}}, &1))
    end)
  end
end
