defmodule Argus.Facts.DiffValuesTest do
  @moduledoc """
  The facts diff over directories that hold union values: equal when
  the values are, whatever their ids; equal to a directory written
  before the column was a value's once a renaming says how that one
  spelled the value; and a seeded change named, whichever side it is
  seeded in.
  """

  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Argus.Facts.Diff
  alias Argus.Test.Values, as: World
  alias Argus.Test.Values.{Extractor, TextExtractor}
  alias Mix.Tasks.Argus.Facts, as: Task

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    text = Path.join(dir, "text")
    values = Path.join(dir, "values")
    {:ok, _} = Argus.Pipeline.run(World.modules(), text, extractors: [TextExtractor])
    {:ok, _} = Argus.Pipeline.run(World.modules(), values, extractors: [Extractor])
    %{text: text, values: values, opts: [extractors: [Extractor], renaming: World.renaming()]}
  end

  defp lines(dir, relation),
    do: dir |> Path.join("#{relation}.facts") |> File.read!() |> String.split("\n", trim: true)

  defp write_lines(dir, relation, lines),
    do: File.write!(Path.join(dir, "#{relation}.facts"), Enum.map(lines, &[&1, "\n"]))

  # A copy of a directory with one relation's lines changed.
  defp seeded(dir, name, relation, change) do
    copy = Path.join(Path.dirname(dir), name)
    File.cp_r!(dir, copy)
    write_lines(copy, relation, change.(lines(copy, relation)))
    copy
  end

  test "an unchanged tree reports nothing, with values and without", ctx do
    for dir <- [ctx.text, ctx.values], opts <- [[], ctx.opts] do
      assert {:ok, %{differing: [], one_sided: {[], []}} = result} = Diff.compare(dir, dir, opts)
      assert Diff.lost(result) == []
    end
  end

  test "values equal the text they were, under the renaming that says how it was spelled",
       ctx do
    for {a, b} <- [{ctx.text, ctx.values}, {ctx.values, ctx.text}] do
      assert {:ok, result} = Diff.compare(a, b, ctx.opts)
      assert result.differing == []
      assert "value_call" in result.compared and "value_idle" in result.compared

      # The given relations are read, not compared, and not rows lost
      # or gained.
      assert result.one_sided == {[], []}
      assert Diff.lost(result) == []
      assert "target__aimed__given" in result.given

      assert Enum.any?(Diff.render(result, a, b), &(&1 =~ "given relation(s) read"))
    end
  end

  test "without the renaming the two differ in the relations that hold values, and only those",
       ctx do
    assert {:ok, result} = Diff.compare(ctx.text, ctx.values, extractors: [Extractor])
    assert Enum.map(result.differing, & &1.relation) == ["value_call", "value_idle"]

    # The value is shown as it is spelled by default.
    [%{first: {_text, [[_caller, spelled] | _]}} | _] = result.differing
    assert spelled =~ ~r/^aimed\(".*", (known|erlang)\(/
  end

  test "ids under another salt are the same values", %{tmp_dir: dir} = ctx do
    salted = Path.join(dir, "salted")

    {:ok, _} =
      Argus.Pipeline.run(World.modules(), salted, extractors: [Extractor], values: [salt: 9])

    assert lines(salted, :value_call) != lines(ctx.values, :value_call)
    assert {:ok, %{differing: []}} = Diff.compare(ctx.values, salted, ctx.opts)
    assert {:ok, %{differing: []}} = Diff.compare(ctx.values, salted, extractors: [Extractor])
  end

  test "a row seeded in the text side is named, in either position", ctx do
    extra = "Seeded:f/0\tat\tSeeded:f/0#1\tknown\tSeeded\tg\t2"
    seeded = seeded(ctx.text, "text-seeded", :value_call, &[extra | &1])

    assert {:ok, %{differing: [difference]}} = Diff.compare(seeded, ctx.values, ctx.opts)
    assert %{relation: "value_call", only: {1, 0}, first: {[row], []}} = difference
    assert row == String.split(extra, "\t")

    assert {:ok, %{differing: [%{relation: "value_call", only: {0, 1}}]}} =
             Diff.compare(ctx.values, seeded, ctx.opts)
  end

  test "a row seeded in the values side is named, as the value spells", ctx do
    # A row taken out of the values side.
    [gone | rest] = lines(ctx.values, :value_call)
    seeded = seeded(ctx.values, "values-row", :value_call, fn _lines -> rest end)

    assert {:ok, %{differing: [difference]}} = Diff.compare(ctx.text, seeded, ctx.opts)
    assert %{relation: "value_call", only: {1, 0}, first: {[[caller, "at" | _]], []}} = difference

    # The row's file holds its caller as the id of the function, which
    # the difference names by its ID.
    [id | _] = String.split(gone, "\t")

    [[mod, name, arity]] =
      for line <- lines(ctx.values, :func_id__mfa__given),
          [^id | parts] <- [String.split(line, "\t")],
          uniq: true,
          do: parts

    assert caller == Argus.Values.function_id({:mfa, mod, name, String.to_integer(arity)})

    assert {:ok, %{differing: [%{relation: "value_call", only: {0, 1}}]}} =
             Diff.compare(seeded, ctx.text, ctx.opts)
  end

  test "a value seeded in a given relation moves every row that holds it", ctx do
    # One callee's name changed where the value is held: no id moves,
    # and the rows that hold the value spell another.
    # (Two modules that give one value give its row twice: every row of
    # the id is changed.)
    seeded =
      seeded(ctx.values, "values-given", :callee__known__given, fn [first | _] = lines ->
        [id | _] = String.split(first, "\t")

        Enum.map(lines, fn line ->
          case String.split(line, "\t") do
            [^id, mod, _name, arity] -> Enum.join([id, mod, "seeded_name", arity], "\t")
            _other -> line
          end
        end)
      end)

    assert {:ok, %{differing: [difference]}} = Diff.compare(ctx.text, seeded, ctx.opts)
    assert %{relation: "value_call", only: {gone, came}, first: {_, [row | _]}} = difference
    assert gone == came and gone > 0
    assert "seeded_name" in row

    assert {:ok, %{differing: [%{relation: "value_call"}]}} =
             Diff.compare(ctx.values, seeded, ctx.opts)
  end

  test "an id whose given row is gone, or stands for two values, is an error naming it", ctx do
    [first | _] = lines(ctx.values, :target__aimed__given)
    [id | _] = String.split(first, "\t")

    seeded =
      seeded(ctx.values, "values-lost", :target__aimed__given, fn lines ->
        Enum.reject(lines, &String.starts_with?(&1, id <> "\t"))
      end)

    assert {:error, {:unspelled, "value_call", why}} = Diff.compare(ctx.text, seeded, ctx.opts)
    assert why =~ "the id #{id} of the type target has no given row"

    seeded =
      seeded(ctx.values, "values-twice", :target__idle__given, fn lines ->
        [id <> "\tSeeded:f/0#0\t1" | lines]
      end)

    assert {:error, {:values_collide, ^seeded, why}} = Diff.compare(ctx.text, seeded, ctx.opts)
    assert why =~ "the id #{id} of the type target stands for two values"
  end

  test "the task takes the renaming from a file, and fails on a seeded change", ctx do
    renaming = Path.join(Path.dirname(ctx.text), "renaming.exs")

    File.write!(renaming, """
    callee = fn
      {:known, mod, name, arity} -> ["known", mod, name, Integer.to_string(arity)]
      {:erlang, name} -> ["erlang", ":erlang", name, ""]
    end

    %{
      target: fn
        {:aimed, site, c} -> ["at", site | callee.(c)]
        {:idle} -> ["nowhere", "", "", "", "", ""]
      end,
      callee: callee
    }
    """)

    args = ["--renaming", renaming, "--extractor", inspect(Extractor)]

    out =
      capture_io(fn -> Task.run(["diff", ctx.text, ctx.values | args]) end)

    assert out =~ "no row differs"
    assert out =~ "given relation(s) read for their values"

    seeded = seeded(ctx.values, "values-task", :value_idle, fn [_line | rest] -> rest end)

    assert_raise Mix.Error, ~r/1 relation\(s\) differ/, fn ->
      capture_io(fn -> Task.run(["diff", ctx.text, seeded | args]) end)
    end

    File.write!(renaming, "[:not, :a, :renaming]")

    assert_raise Mix.Error, ~r/is not a renaming/, fn ->
      Task.run(["diff", ctx.text, ctx.values | args])
    end
  end

  test "a directory holds a column as text for a type it has no given relation of, whatever it holds of another",
       %{tmp_dir: dir} do
    # Written before `supervisor_site`'s site was a `where`, and after a
    # source was a value: the one column is text, the directory holds
    # values all the same.
    declared = Argus.Values.declared()
    before = Path.join(dir, "before")
    now = Path.join(dir, "now")

    write = fn to, facts ->
      File.mkdir_p!(to)

      for {relation, rows} <- facts,
          do: write_lines(to, relation, Enum.map(rows, &Enum.join(&1, "\t")))
    end

    source = Argus.Values.encode(%{return_var: [["M:f/0", {:self}]]}, declared)
    sources = Map.take(source, [:return_var, :source__self__given])

    write.(
      before,
      Map.put(sources, :supervisor_site, [["Sup", "Sup:init/1#3"], ["Dyn", "dynamic"]])
    )

    placed =
      Argus.Values.encode(
        %{supervisor_site: [["Sup", {:at, "Sup:init/1#3"}], ["Dyn", {:somewhere}]]},
        declared
      )

    write.(
      now,
      Map.merge(
        sources,
        Map.take(placed, [:supervisor_site, :where__at__given, :where__somewhere__given])
      )
    )

    renaming = %{
      "where" => fn
        {:at, site} -> [site]
        {:nowhere} -> [""]
        {:somewhere} -> ["dynamic"]
      end
    }

    for {a, b} <- [{before, now}, {now, before}] do
      assert {:ok, result} = Diff.compare(a, b, renaming: renaming)
      assert result.differing == []
      assert "supervisor_site" in result.compared
    end

    # A site that moved is named, the text side as it is.
    moved = seeded(now, "moved", :supervisor_site, fn [_line | rest] -> rest end)

    assert {:ok, %{differing: [%{relation: "supervisor_site", only: {1, 0}}]}} =
             Diff.compare(before, moved, renaming: renaming)
  end
end
