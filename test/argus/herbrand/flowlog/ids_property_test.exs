defmodule Herbrand.FlowLog.IdsPropertyTest do
  @moduledoc """
  The ids FlowLog's engines write, held to a value's id as it is stated
  (`Herbrand.Test.Ids`): every id in an output of a lowered program is
  the id of the value it is read back as, whether a rule of the solve
  built the value (the engine's `hash128`) or an input gave it
  (`Herbrand.Values.encode/2`). The reference engine is held to the same
  statement in `Herbrand.InvariantsPropertyTest`, so an id is equal
  across the three exactly where the value is.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Test.GenerateValues
  alias Herbrand.Test.Ids
  alias Herbrand.Test.Property

  @moduletag :tmp_dir

  defmodule Nested do
    @moduledoc false
    use Herbrand.Rules

    type item :: leaf(n: number) | wrap(inner: item) | pair(left: item, rest: items)
    type items :: list(item)

    input seen(n: number)
    input held(item: item)

    relation built(item: item)
    output built
    relation both(item: item)
    output both

    rule built({:wrap, {:leaf, n}}), do: seen(n)
    rule built({:pair, {:leaf, n}, [{:wrap, i}]}), do: seen(n) and held(i)

    # A given value joined with the same value built.
    rule both(i) do
      built(i)
      held(i)
    end
  end

  # What an engine wrote for the lowered program over the inputs, by
  # file, as text: the lowered text solved as it is, with no sidecar to
  # read its ids back, and the files it wrote read as they are
  # (`Argus.FlowLog.run/3` answers rows as the host spells them, a number
  # an integer, which is no text of a file).
  defp written(prepared, inputs, dir, engine) do
    facts = Path.join(dir, "facts-#{System.unique_integer([:positive])}")
    out = Path.join(facts, "out")
    File.mkdir_p!(out)
    path = Path.join(facts, "program.dl")
    File.write!(path, prepared.text)

    with {:ok, files} <- Herbrand.FlowLog.inputs(prepared, inputs) do
      for {file, rows} <- files, do: File.write!(Path.join(facts, file), Argus.Tsv.encode(rows))

      case Argus.FlowLog.run(facts, path, engine: engine, progress: false, output_dir: out) do
        {:ok, result} ->
          files =
            for %{name: name, file: file} <- prepared.manifest.outputs,
                is_map_key(result, name),
                into: %{},
                do:
                  {file, out |> Path.join(file) |> File.read!() |> Argus.FlowLog.decode_output()}

          {:ok, files}

        # A limit the program sets, or a failure: no file to compare.
        unanswered ->
          unanswered
      end
    end
  end

  @tag :flowlog
  @tag timeout: 600_000
  property "the generic engine writes each value's id as its statement gives it", %{tmp_dir: dir} do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.program(),
            max_runs: Property.runs(40)
          ) do
      {:ok, prepared} = Herbrand.FlowLog.prepare(Herbrand.TestCheck.check!(program))

      assert Ids.same(prepared, written(prepared, inputs, dir, :generic)) == :ok,
             "#{Property.show(program, :values)}\ninputs: #{inspect(inputs, limit: :infinity)}"
    end
  end

  for engine <- [:generic, :compiled] do
    @tag :flowlog
    @tag parity: engine == :compiled
    @tag timeout: 900_000
    test "the #{engine} engine gives a value it builds the id of the same value given", %{
      tmp_dir: dir
    } do
      program = Herbrand.Link.link!(Nested)
      {:ok, prepared} = Herbrand.FlowLog.prepare(Herbrand.TestCheck.check!(program))

      inputs = %{
        "seen" => [[1], [2]],
        "held" => [
          [{:wrap, {:leaf, 1}}],
          [{:leaf, 7}],
          [{:pair, {:leaf, 2}, [{:wrap, {:leaf, 7}}]}]
        ]
      }

      solved = written(prepared, inputs, dir, unquote(engine))
      assert {:ok, files} = solved
      assert Ids.same(prepared, solved) == :ok

      # The join of built and given holds only because the two are one id.
      assert {:ok, %{"both" => both}} = Herbrand.FlowLog.answer(prepared, {:ok, files})

      assert both ==
               Enum.sort([[{:pair, {:leaf, 2}, [{:wrap, {:leaf, 7}}]}], [{:wrap, {:leaf, 1}}]])
    end
  end
end
