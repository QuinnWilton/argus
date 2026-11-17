defmodule Argus.Rules.BlockingTiersTest do
  @moduledoc """
  `call_cycle_path`, a preference by witness and module whose first
  tier marks an edge found through a message tag, and fires on no saved
  fact set: both tiers on the reference engine, each in a group of its
  own.

  The program is the analysis with the relations the tiers read given
  rows directly, from inputs of the test's own.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Idioms

  defmodule Seeded do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Analyses.Blocking

    # The ring's two modules are columns of the input: a module's name
    # is sealed, and a rule here that wrote one out would be making it.
    relation given_edge(
               a: module_name,
               b: module_name,
               from_mod: module_name,
               to_mod: module_name,
               witness: func_id
             ),
             mode: :mutable

    input given_edge
    relation given_tag(witness: func_id, to_mod: module_name), mode: :mutable
    input given_tag
    relation given_site(witness: func_id, to_mod: module_name, site: instr_id), mode: :mutable
    input given_site

    rule ring_edge(a: a, b: b, from_mod: from, to_mod: to, witness: w) do
      given_edge(a: a, b: b, from_mod: from, to_mod: to, witness: w)
    end

    rule reaches_tag_dependency(w, to), do: given_tag(w, to)
    rule sync_site_or_empty(w, {:mod, to}, {:at, site}), do: given_site(w, to, site)
  end

  test "an edge of a cycle is by tag where the witness reaches the module through one, and static otherwise" do
    rows =
      Idioms.solve(Seeded, %{
        "given_edge" => [
          [a: "A", b: "B", from_mod: "A", to_mod: "B", witness: "A:ask/0"],
          [a: "A", b: "B", from_mod: "B", to_mod: "A", witness: "B:ask/0"]
        ],
        "given_tag" => [[witness: "A:ask/0", to_mod: "B"]],
        "given_site" => [
          [witness: "A:ask/0", to_mod: "B", site: "A:ask/0#3"],
          [witness: "B:ask/0", to_mod: "A", site: "B:ask/0#5"]
        ]
      })

    # One row a witness and module: the tag tier's where a tag
    # attributes the call, with no static row beside it.
    assert rows["call_cycle_path"] == [
             ["A", "B", "A", "B", "A:ask/0", "tag", {:at, "A:ask/0#3"}],
             ["A", "B", "B", "A", "B:ask/0", "static", {:at, "B:ask/0#5"}]
           ]
  end
end
