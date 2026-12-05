defmodule Argus.FlowLog.OptionsTest do
  @moduledoc """
  An option a solve does not take is refused by name. Read by nobody it
  changed nothing, and a caller that went on passing one that had been
  removed (`confirm:`) had tests that passed for no reason.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.FlowLog

  @solve [:engine, :profile, :progress, :timeout, :workers]
  @write [:inputs]
  @identity [:store]

  # A rule module is never reached: the options are read first.
  defp calls do
    [
      {"solve/3", @solve, &FlowLog.solve(NoSuchRules, %{}, &1)},
      {"write/3", @write, &FlowLog.write(NoSuchRules, "/nonexistent/program.dl", &1)},
      {"identity/2", @identity, &FlowLog.identity(NoSuchRules, &1)}
    ]
  end

  property "an option no entry point takes raises, naming it and the ones there are" do
    names = Enum.map([:confirm, :bogus, :time_out, :values, :stores, :worker], &constant/1)

    check all(
            unknown <- one_of([atom(:alphanumeric) | names]),
            {function, known, call} <- member_of(calls()),
            unknown not in known,
            kept <- list_of(member_of(known), max_length: 3),
            at <- integer(0..3)
          ) do
      opts = List.insert_at(Enum.map(kept, &{&1, nil}), at, {unknown, 1})
      error = assert_raise ArgumentError, fn -> call.(opts) end
      message = Exception.message(error)

      assert message =~ "Argus.FlowLog.#{function} takes no option `#{inspect(unknown)}`"
      for option <- known, do: assert(message =~ "`#{inspect(option)}`")
    end
  end

  test "options that are no keyword list are refused as such" do
    assert_raise ArgumentError, ~r/takes its options as a keyword list/, fn ->
      FlowLog.solve(NoSuchRules, %{}, [:bogus])
    end
  end

  test "the options an entry point takes get past the check" do
    # No rule module of that name: the answer is the lowering's.
    assert FlowLog.identity(NoSuchRules, store: Roux.Blob.temporary()) == :error
  end
end
