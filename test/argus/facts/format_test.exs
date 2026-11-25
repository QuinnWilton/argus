defmodule Argus.Facts.FormatTest do
  @moduledoc """
  A facts directory says the format its ids are written in, and a
  program that reads a value from its inputs is solved only over one
  that says this version's: a directory written when an id was computed
  otherwise joins nothing on a value, and would answer fewer rows
  without a word.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Facts.Format
  alias Argus.FlowLog

  @moduletag :tmp_dir

  defmodule Held do
    @moduledoc false
    use Herbrand.Rules

    type place :: at(name: symbol, line: number)

    input seen(place: place)
    relation named(name: symbol)
    output named

    rule named(name), do: seen({:at, name, _})
  end

  defmodule Plain do
    @moduledoc false
    use Herbrand.Rules

    input word(name: symbol)
    relation named(name: symbol)
    output named

    rule named(name), do: word(name)
  end

  defmodule Built do
    @moduledoc false
    use Herbrand.Rules

    type place :: at(name: symbol, line: number)

    input word(name: symbol)
    relation placed(place: place)
    output placed

    rule placed({:at, name, 1}), do: word(name)
  end

  # What a directory's marker may hold: nothing, this format, another
  # number, or text that is no format.
  defp marker do
    one_of([
      constant(:absent),
      constant({:text, "#{Format.format()}\n"}),
      map(positive_integer(), &{:text, "#{&1}\n"}),
      map(string(:printable, max_length: 12), &{:text, &1})
    ])
  end

  defp said({:text, text}) do
    case Integer.parse(String.trim(text)) do
      {format, ""} when format > 0 -> format
      _other -> :unreadable
    end
  end

  defp said(:absent), do: :none

  property "a directory is read exactly when it says this version's format", %{tmp_dir: tmp} do
    check all(marker <- marker()) do
      dir = Path.join(tmp, "d#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      with {:text, text} <- marker, do: File.write!(Path.join(dir, Format.file()), text)

      said = said(marker)
      assert Format.read(dir) == said

      if said == Format.format() do
        assert Format.check(dir) == :ok
      else
        assert {:error, {:facts_format, ^dir, ^said} = refusal} = Format.check(dir)
        # The refusal says what to do about it, by the name `describe_error/1` answers.
        message = FlowLog.describe_error(refusal)
        assert message == Format.describe(refusal)
        assert message =~ dir and message =~ "Extract the facts again"
      end

      # Marking makes it this version's, whatever it said.
      assert Format.mark(dir) == :ok
      assert Format.check(dir) == :ok
    end
  end

  test "what extraction writes is marked", %{tmp_dir: tmp} do
    beam = :code.which(Argus.Tsv) |> List.to_string()
    assert {:ok, dir} = Argus.Pipeline.run([beam], Path.join(tmp, "run"))
    assert Format.check(dir) == :ok

    {:ok, facts} = Argus.Pipeline.extract([beam])
    written = Path.join(tmp, "written")
    File.mkdir_p!(written)
    assert :ok = Argus.Pipeline.write_facts(facts, written)
    assert Format.check(written) == :ok
  end

  describe "a solve over a directory" do
    @describetag :flowlog

    # A directory of the program's inputs, written by hand as this
    # version writes ids, and marked or not.
    defp facts(dir, rows, mark?) do
      File.mkdir_p!(dir)
      {:ok, prepared} = Herbrand.FlowLog.prepare(checked(Held))
      {:ok, files} = Herbrand.FlowLog.inputs(prepared, %{"seen" => rows})
      for {file, rows} <- files, do: File.write!(Path.join(dir, file), Argus.Tsv.encode(rows))
      if mark?, do: :ok = Format.mark(dir)
      dir
    end

    defp checked(module) do
      {:ok, elaborated} = Herbrand.check(module, interface: false)
      elaborated
    end

    test "that says no format is refused by a program that reads values, and solved once marked",
         %{tmp_dir: tmp} do
      dir = facts(Path.join(tmp, "old"), [[{:at, "a", 1}], [{:at, "b", 2}]], false)

      assert {:error, {:facts_format, ^dir, :none}} = FlowLog.solve(Held, {:facts, dir})

      {:ok, path} = FlowLog.write(Held, Path.join(tmp, "held.dl"))
      assert {:error, {:facts_format, ^dir, :none}} = FlowLog.run(dir, path)

      # Another version's number is refused as no number is.
      File.write!(Path.join(dir, Format.file()), "1\n")
      assert {:error, {:facts_format, ^dir, 1}} = FlowLog.solve(Held, {:facts, dir})
      assert {:error, {:facts_format, ^dir, 1}} = FlowLog.run(dir, path)

      :ok = Format.mark(dir)
      assert {:ok, %{"named" => [["a"], ["b"]]}} = FlowLog.solve(Held, {:facts, dir})
      assert {:ok, %{"named" => rows}} = FlowLog.run(dir, path)
      assert Enum.sort(rows) == [["a"], ["b"]]
    end

    test "is read unmarked by a program that reads no value from it", %{tmp_dir: tmp} do
      dir = Path.join(tmp, "plain")
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "word.facts"), "a\nb\n")

      assert {:ok, %{"named" => [["a"], ["b"]]}} = FlowLog.solve(Plain, {:facts, dir})

      # One that builds values and is given none reads no id either.
      assert {:ok, %{"placed" => [[{:at, "a", 1}], [{:at, "b", 1}]]}} =
               FlowLog.solve(Built, {:facts, dir})
    end
  end
end
