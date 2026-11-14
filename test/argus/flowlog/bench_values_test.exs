defmodule Argus.FlowLog.BenchValuesTest do
  @moduledoc """
  `bench --against` across a change that makes a column a value's: a
  program that holds union values measured as it was written, held to
  the run saved of the program that held the same things as text, by
  the renaming that says how the text spelled them. Nothing is reported
  when the two find the same, and a change seeded on either side is
  named.
  """

  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Argus.FlowLog.Bench
  alias Argus.Test.Values, as: World
  alias Argus.Test.Values.{Direct, Extractor, TextDirect, TextExtractor}

  @moduletag :flowlog
  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  # The program before and after the change go by one name, as a
  # shipped program does across a commit: each is written to the same
  # file in a directory of its own, and measured under that file's name.
  setup %{tmp_dir: dir} do
    text = Path.join(dir, "text")
    values = Path.join(dir, "values")
    {:ok, _} = Argus.Pipeline.run(World.modules(), text, extractors: [TextExtractor])
    {:ok, _} = Argus.Pipeline.run(World.modules(), values, extractors: [Extractor])

    program = Path.join(dir, "direct.dl")
    %{text: text, values: values, program: program}
  end

  defp write!(module, program, values \\ []) do
    {:ok, ^program} = Argus.FlowLog.write(Herbrand.Link.trace!(module), program, values: values)
    program
  end

  defp measure!(facts, program, opts \\ []) do
    {:ok, measure} = Bench.measure(facts, program, [edits: 0, engine: :generic] ++ opts)
    measure
  end

  # A copy of a facts directory without one line of a relation.
  defp without_a_row(dir, relation) do
    copy = dir <> "-seeded"
    File.cp_r!(dir, copy)
    path = Path.join(copy, "#{relation}.facts")
    [_gone | rest] = path |> File.read!() |> String.split("\n", trim: true)
    File.write!(path, Enum.map(rest, &[&1, "\n"]))
    copy
  end

  test "the outputs measured are the written program's, the values spelled", ctx do
    measure = measure!(ctx.values, write!(Direct, ctx.program), renaming: World.renaming())

    assert measure.outcome == "ok"
    assert Map.keys(measure.outputs) |> Enum.sort() == ~w[callee_of idle whole wrapped]
    for {_name, %{rows: rows}} <- measure.outputs, do: assert(rows > 0)
  end

  test "the same rows as the text program's, under the renaming; other rows without it", ctx do
    was = measure!(ctx.text, write!(TextDirect, ctx.program))
    assert Map.keys(was.outputs) |> Enum.sort() == ~w[callee_of idle whole wrapped]

    is = measure!(ctx.values, write!(Direct, ctx.program), renaming: World.renaming())
    assert [%{outputs: :same}] = Bench.compare([was], [is])
    assert [%{outputs: :same}] = Bench.compare([is], [was])

    # Without the renaming a value is spelled as one column, which the
    # text never was: every output that holds one differs, and `idle`,
    # which holds none, does not.
    plain = measure!(ctx.values, ctx.program)
    assert [%{outputs: changed}] = Bench.compare([was], [plain])
    assert Enum.map(changed, &elem(&1, 0)) == ~w[callee_of whole wrapped]
  end

  test "ids under another salt are the same rows", %{tmp_dir: dir} = ctx do
    is = measure!(ctx.values, write!(Direct, ctx.program))

    salted = Path.join(dir, "salted")

    {:ok, _} =
      Argus.Pipeline.run(World.modules(), salted, extractors: [Extractor], values: [salt: 4])

    again = measure!(salted, write!(Direct, ctx.program, salt: 4))
    assert [%{outputs: :same}] = Bench.compare([is], [again])
  end

  test "a change seeded in the values' facts is named", ctx do
    was = measure!(ctx.text, write!(TextDirect, ctx.program))
    seeded = without_a_row(ctx.values, :value_call)
    is = measure!(seeded, write!(Direct, ctx.program), renaming: World.renaming())

    assert [%{outputs: changed}] = Bench.compare([was], [is])
    assert {"whole", before, now} = List.keyfind(changed, "whole", 0)
    assert now == before - 1
    refute List.keymember?(changed, "idle", 0)
  end

  test "a change seeded in the text's facts is named", ctx do
    seeded = without_a_row(ctx.text, :value_call)
    was = measure!(seeded, write!(TextDirect, ctx.program))
    is = measure!(ctx.values, write!(Direct, ctx.program), renaming: World.renaming())

    assert [%{outputs: changed}] = Bench.compare([was], [is])
    assert {"whole", before, now} = List.keyfind(changed, "whole", 0)
    assert now == before + 1
  end

  test "a change seeded in a rule is named", ctx do
    defmodule Narrower do
      @moduledoc false
      use Herbrand.Rules

      include Argus.Test.Values.Facts

      relation callee_of(caller: func_id, callee: callee)
      output callee_of
      relation idle(func: func_id)
      output idle
      relation whole(caller: func_id, target: target)
      output whole
      relation wrapped(caller: func_id, hop: hop)
      output wrapped

      # `Direct`, but for the callees of :erlang.
      rule callee_of(f, {:known, m, n, a}), do: value_call(f, {:at, _, {:known, m, n, a}})
      rule idle(f), do: value_idle(f, {:nowhere})
      rule whole(f, t), do: value_call(f, t)
      rule wrapped(f, {:direct, c}), do: callee_of(f, c)
    end

    was = measure!(ctx.text, write!(TextDirect, ctx.program))
    is = measure!(ctx.values, write!(Narrower, ctx.program), renaming: World.renaming())

    assert [%{outputs: changed}] = Bench.compare([was], [is])
    assert Enum.map(changed, &elem(&1, 0)) == ~w[callee_of wrapped]
    for {_name, before, now} <- changed, do: assert(now < before)
  end

  test "a solve that gave two values one id is measured as failed", ctx do
    measure = measure!(ctx.values, write!(Direct, ctx.program, bits: 2))
    assert measure.outcome =~ "failed: two values of the type"
    assert measure.outputs == %{}
  end

  test "the task compares against a saved run under a renaming read from a file",
       %{tmp_dir: dir} = ctx do
    saved = Path.join(dir, "saved.json")
    renaming = Path.join(dir, "renaming.exs")

    File.write!(renaming, """
    callee = fn
      {:known, mod, name, arity} -> ["known", mod, name, Integer.to_string(arity)]
      {:erlang, name} -> ["erlang", ":erlang", name, ""]
    end

    %{
      "target" => fn
        {:at, site, c} -> ["at", site | callee.(c)]
        {:nowhere} -> ["nowhere", "", "", "", "", ""]
      end,
      "callee" => callee,
      "hop" => fn {:direct, c} -> ["direct" | callee.(c)] end
    }
    """)

    bench = fn facts, args ->
      capture_io(fn ->
        Mix.Tasks.Argus.Flowlog.run(
          ["bench", facts, ctx.program, "--engine", "generic", "--edits", "0"] ++ args
        )
      end)
    end

    write!(TextDirect, ctx.program)
    assert bench.(ctx.text, ["--save", saved]) =~ "saved 1 measure(s)"

    write!(Direct, ctx.program)
    args = ["--against", saved, "--renaming", renaming]

    assert bench.(ctx.values, args) =~
             "every output is the same rows as the saved run's (1 programs)"

    seeded = bench.(without_a_row(ctx.values, :value_call), args)
    assert seeded =~ "outputs differ from the saved run's"
    assert seeded =~ ~r/direct\.dl: whole: \d+ -> \d+ rows/
  end
end
