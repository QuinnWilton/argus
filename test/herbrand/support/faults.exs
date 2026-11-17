# A mutation check on the properties themselves, by hand-made faults.
#
#     elixir test/herbrand/support/faults.exs            # every fault
#     elixir test/herbrand/support/faults.exs NAME ...   # the faults named
#     elixir test/herbrand/support/faults.exs --all ...   # run the examples too
#     elixir test/herbrand/support/faults.exs --list
#
# Each fault below is one edit of the library's source that makes it
# wrong in a way a reader could have written. The script makes the edit,
# runs the properties (`mix test --only property`), puts the source back,
# and says which properties failed. A fault no property fails on is a
# claim the properties do not hold, and the script exits 1 for it. With
# `--all` the whole suite is run and the example tests that failed are
# listed beside the properties: what an example holds and no property
# does is a property to write, or an example to keep.
#
# It edits `lib/`, so it runs in a scratch export of the package
# (`export.sh`) and nowhere else: it refuses a tree that holds a host's
# code, and it is no part of the suite. A property is run at its default
# number of runs unless `HERBRAND_PROPERTY_RUNS` says otherwise, and at
# one seed (`HERBRAND_FAULT_SEED`, 1 unless given), so a fault a property
# catches at some seeds only is reported as it fell at that one.

defmodule Herbrand.Faults do
  @moduledoc false

  @doc """
  The faults: a name, what the fault is, the file, the text taken out
  and the text put in its place. The text taken out is in the file
  exactly once.
  """
  def faults do
    [
      %{
        name: "inline-call-unrenamed",
        what:
          "the inline pass leaves a rule's variables as they are inside a function's " <>
            "arguments (a rule that leaves a column to its reader, `y = range(0, x)`)",
        file: "lib/herbrand/pass/inline.ex",
        old: "  defp replace(value, renamed), do: IR.map_parts(value, &replace(&1, renamed))",
        new:
          "  defp replace(%IR.Call{} = call, _renamed), do: call\n" <>
            "  defp replace(value, renamed), do: IR.map_parts(value, &replace(&1, renamed))"
      },
      %{
        name: "inline-negated-test-opposite",
        what: "a negated test `not (a < b)` is written `a > b`, which forgets `a = b`",
        file: "lib/herbrand/pass/inline.ex",
        old: "@opposite %{eq: :ne, ne: :eq, lt: :ge, ge: :lt, gt: :le, le: :gt}",
        new: "@opposite %{eq: :ne, ne: :eq, lt: :gt, ge: :lt, gt: :le, le: :gt}"
      },
      %{
        name: "inline-unread-aggregate",
        what:
          "an aggregated column of an inline relation left unread is taken to have a " <>
            "value, where a `max` over nothing has none",
        file: "lib/herbrand/pass/inline.ex",
        old: "  defp total?(%IR.Aggregate{op: op}), do: op == :count",
        new: "  defp total?(%IR.Aggregate{}), do: true"
      },
      %{
        name: "decided-condition-tied",
        what:
          "a preference inside a recursion is taken for decided where the earlier " <>
            "rule's condition shares a variable that is no grouping column with the rest",
        file: "lib/herbrand/pass/decided.ex",
        old: "    if in_common -- group == [] and named -- bound == [] do",
        new: "    if named -- bound == [] do"
      }
    ]
  end

  def main(args) do
    if File.dir?("lib/argus") or not File.exists?("lib/herbrand.ex") do
      IO.puts(
        :stderr,
        "faults.exs edits lib/: run it at the root of a scratch export of Herbrand"
      )

      System.halt(2)
    end

    case args do
      ["--list"] ->
        for fault <- faults(), do: IO.puts("#{fault.name}\n    #{fault.what}")

      args ->
        {all?, names} = {"--all" in args, args -- ["--all"]}
        chosen = Enum.filter(faults(), &(names == [] or &1.name in names))

        for name <- names, name not in Enum.map(faults(), & &1.name) do
          IO.puts(:stderr, "no fault is named #{name}")
          System.halt(2)
        end

        results = Enum.map(chosen, &{&1, run(&1, all?)})
        report(results)

        if Enum.any?(results, fn {_fault, caught} -> properties(caught) == [] end),
          do: System.halt(1)
    end
  end

  defp properties(caught), do: for({:property, name} <- caught, do: name)

  # The properties that fail with the fault in place, by name, and with
  # `all?` the tests too.
  defp run(%{name: name, file: file, old: old, new: new}, all?) do
    source = File.read!(file)

    case length(String.split(source, old)) - 1 do
      1 -> :ok
      found -> raise "#{name}: the text to take out of #{file} is there #{found} times, not once"
    end

    IO.puts("#{name} ...")
    File.write!(file, String.replace(source, old, new))

    try do
      seed = System.get_env("HERBRAND_FAULT_SEED", "1")

      only = if all?, do: [], else: ["--only", "property"]

      {output, _status} =
        System.cmd("mix", ["test", "--seed", seed] ++ only,
          env: [{"MIX_ENV", "test"}],
          stderr_to_stdout: true
        )

      File.mkdir_p!("tmp/faults")
      File.write!("tmp/faults/#{name}.log", output)

      if output =~ ~r/Compilation error|== Compilation error/ do
        raise "#{name}: the fault does not compile (tmp/faults/#{name}.log)"
      end

      for [_all, kind, failed] <- Regex.scan(~r/^\s+\d+\) (property|test) (.+)$/m, output),
          do: {String.to_atom(kind), failed}
    after
      File.write!(file, source)
    end
  end

  defp report(results) do
    IO.puts("")

    for {fault, caught} <- results do
      held = if properties(caught) == [], do: "NOT CAUGHT", else: "caught    "
      IO.puts("#{held}  #{fault.name}: #{fault.what}")
      for {kind, failed} <- caught, do: IO.puts("              #{kind} #{failed}")
    end

    missed = Enum.count(results, fn {_fault, caught} -> properties(caught) == [] end)
    IO.puts("\n#{length(results) - missed} of #{length(results)} faults caught by a property")
  end
end

Herbrand.Faults.main(System.argv())
