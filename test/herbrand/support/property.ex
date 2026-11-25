defmodule Herbrand.Test.Property do
  @moduledoc """
  What the property tests over generated programs share: how many runs
  a property is given, and how a failing program is shown to a reader.
  """

  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Test.Answers

  @typedoc """
  What made a program, which decides what its text leaves unsaid:
  `Herbrand.Test.Generate.program/0` (`:plain`), its `featured/0`,
  `Herbrand.Test.GenerateDialect` or `Herbrand.Test.GenerateValues`.
  """
  @type kind :: :plain | :featured | :dialect | :values

  @doc "The runs a property is given: `HERBRAND_PROPERTY_RUNS`, or its own default."
  @spec runs(pos_integer()) :: pos_integer()
  def runs(default) do
    case System.get_env("HERBRAND_PROPERTY_RUNS") do
      nil -> default
      runs -> String.to_integer(runs)
    end
  end

  @doc """
  The first `count` values of a generator, the same for one seed of the
  suite (`mix test --seed`): what a test that counts over a draw
  counts over, so that a count that fails fails again at its seed.
  `Enum.take/2` of a generator starts from a seed of its own each time
  it is called.
  """
  @spec draw(StreamData.t(value), pos_integer(), integer()) :: [value] when value: term()
  def draw(generator, count, seed \\ ExUnit.configuration()[:seed]) do
    key = {__MODULE__, make_ref()}
    Process.put(key, [])

    {:ok, _ran} =
      StreamData.check_all(
        generator,
        [initial_seed: {seed, seed, seed}, max_runs: count],
        fn value ->
          Process.put(key, [value | Process.get(key)])
          {:ok, nil}
        end
      )

    key |> Process.delete() |> Enum.reverse()
  end

  @doc """
  The steps a failing program of a property over whole programs is
  shrunk by. A program is some hundreds of choices and each step runs
  the property again, so an uncapped shrink of a slow property is
  minutes: this many steps shortens the program to a few rules, and the
  report comes in seconds.
  """
  @spec shrinks() :: pos_integer()
  def shrinks, do: 60

  @doc "A generated program as text a reader can run, with what the text does not say."
  @spec show(IR.Program.t(), kind()) :: String.t()
  def show(program, :plain), do: Emit.emit(program)

  # FlowLog's text does not spell the features, so the lowered program
  # is shown with what was lowered.
  def show(program, :featured) do
    marks =
      for statement <- program.statements, line <- marks(statement), do: line

    Enum.join(marks, "\n") <>
      "\nlowered:\n" <>
      Emit.emit(Pass.lower(Herbrand.TestCheck.check!(program), :flowlog).program)
  end

  # The program as its lowered text, with what the text does not say.
  def show(program, :dialect) do
    inline = for %IR.Relation{name: name, inline: true} <- program.statements, do: name

    written =
      Emit.emit(
        Pass.lower(Herbrand.TestCheck.check!(program), [:range]).program
        |> unranged()
      )

    "inline: #{inspect(inline)}\nwith inline relations written in (`range_` is `range`):\n#{written}\nlowered:\n" <>
      Emit.emit(Pass.lower(Herbrand.TestCheck.check!(program), :flowlog).program)
  rescue
    error -> "(not shown: #{Exception.message(error)})"
  end

  # FlowLog's text spells no value, so a failing program is shown as
  # its IR and as what it lowers to.
  def show(program, :values) do
    written =
      for statement <- program.statements,
          is_struct(statement, IR.Rule) or is_struct(statement, IR.Fact) or
            is_struct(statement, IR.Relation) do
        inspect(statement, limit: :infinity, printable_limit: :infinity)
      end

    lowered =
      case Answers.lowered(program) do
        {:ok, lowered, _boundary} -> Emit.emit(lowered)
        {:error, reason} -> inspect(reason)
      end

    Enum.join(written, "\n") <> "\nlowered:\n" <> lowered
  end

  defp marks(%IR.Component{body: body}), do: Enum.flat_map(body, &marks/1)

  defp marks(%IR.Relation{name: name, fields: fields, prefer: by}) do
    witnesses = for %IR.Field{name: field, type: {:witness, _}} <- fields, do: field

    if(by, do: ["#{name} prefers by #{inspect(by)}"], else: []) ++
      if witnesses == [], do: [], else: ["#{name} has witnesses #{inspect(witnesses)}"]
  end

  defp marks(%IR.Rule{heads: [head | _], tier: tier}) when tier > 0,
    do: ["a rule of #{head.relation} is in tier #{tier}"]

  defp marks(_other), do: []

  # FlowLog's text spells no range: for a reader, the call as written.
  defp unranged(%IR.Program{statements: statements} = program) do
    %{program | statements: Enum.map(statements, &unranged/1)}
  end

  defp unranged(%IR.Rule{body: body} = rule), do: %{rule | body: Enum.map(body, &unranged/1)}

  defp unranged(%IR.Compare{right: %IR.Call{name: "range"} = call} = compare),
    do: %{compare | right: %{call | name: "range_"}}

  defp unranged(%IR.Compare{left: %IR.Call{name: "range"} = call} = compare),
    do: %{compare | left: %{call | name: "range_"}}

  defp unranged(other), do: other
end
