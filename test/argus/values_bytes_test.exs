defmodule Argus.ValuesBytesTest do
  @moduledoc """
  A value's id over bytes that are not UTF-8 text: the id the host
  writes in a fact file (`Argus.Values.encode/3`) is the id an engine
  computes when a rule builds the same value from the same text.

  A field is any binary, and an engine's symbols are UTF-8 text: a byte
  no valid sequence holds is a character of the engine's own there
  (`Argus.Tsv`). The two hash one value only if they hash the same
  bytes for it, and a rule that builds a value joins the facts' only if
  they do.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Values.Extractor

  @moduletag :flowlog
  @moduletag :tmp_dir

  defmodule Rebuilt do
    @moduledoc """
    Builds a `callee` from each name and answers the ones the facts
    hold too: a join of an id the engine computed with one it was given.
    """
    use Herbrand.Rules

    include Argus.Test.Values.Types

    relation named(name: symbol), mode: :mutable
    input named
    relation handed(callee: callee), mode: :mutable
    input handed

    relation built(callee: callee)
    relation both(callee: callee)
    output both

    rule built({:erlang, n}), do: named(n)
    rule both(c), do: built(c) and handed(c)
  end

  # Text, a byte no UTF-8 sequence holds (alone and inside text), and
  # the characters an engine holds such a byte as, written as text.
  @names [
    "plain",
    "ünï",
    <<0xFF>>,
    "a" <> <<0xFF>> <> "b",
    <<0xC3>>,
    <<0x10FF00::utf8>>,
    <<0x10FF80::utf8>>,
    <<0x10FFFF::utf8>>
  ]

  test "a rule builds the id the host wrote, whatever bytes the value holds", %{tmp_dir: dir} do
    declared = Argus.Values.declared([Extractor])

    declared = %{
      declared
      | columns: Map.put(declared.columns, :handed, callee: {:value, :callee})
    }

    values = for name <- @names, do: {:erlang, name}
    encoded = Argus.Values.encode(%{handed: Enum.map(values, &[&1])}, declared)

    # Every given relation has a file, as a facts directory has.
    given = for %{name: name} <- Argus.Values.given(declared.types), into: %{}, do: {name, []}
    files = given |> Map.merge(encoded) |> Map.put(:named, Enum.map(@names, &[&1]))

    for {relation, rows} <- files do
      File.write!(Path.join(dir, "#{relation}.facts"), Argus.Tsv.encode(rows))
    end

    assert {:ok, %{"both" => both}} = Argus.FlowLog.solve(Rebuilt, {:facts, dir})
    assert Enum.sort(both) == Enum.sort(Enum.map(values, &[&1]))
  end
end
