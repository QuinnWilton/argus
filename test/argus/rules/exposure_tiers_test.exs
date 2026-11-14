defmodule Argus.Rules.ExposureTiersTest do
  @moduledoc """
  `unredacted_secret_inferred`, a preference by schema whose two tiers
  both read what a prior judges a secret, so neither fires on a saved
  fact set: each tier on the reference engine, in a schema of its own.

  The program is the analysis with the relations the tiers read given
  rows directly, from inputs of the test's own.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Idioms

  defmodule Seeded do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Analyses.Exposure

    relation given_secret(mod: symbol, field: symbol, permille: number), mode: :mutable
    input given_secret
    relation given_redacting(mod: symbol), mode: :mutable
    input given_redacting

    rule printed_inferred_secret(mod: m, field: f, kind: "token", permille: p) do
      given_secret(m, f, p)
    end

    rule schema_redacts_something(m), do: given_redacting(m)
    rule hides_via(m, "derive"), do: given_secret(mod: m)
    rule schema_anchor(m, m <> ":__struct__/0"), do: given_secret(mod: m)
  end

  test "a schema that redacts something is aware of the field it prints, and one that redacts nothing is not" do
    rows =
      Idioms.solve(Seeded, %{
        "given_secret" => [
          [mod: "Careful", field: "api_token", permille: 950],
          [mod: "Careless", field: "session_key", permille: 920]
        ],
        "given_redacting" => [[mod: "Careful"]]
      })

    # One row a schema: the aware tier's where the schema redacts
    # something, with no unaware row beside it, and the unaware tier's
    # where it redacts nothing.
    assert rows["unredacted_secret_inferred"] == [
             ["Careful", "api_token", "token", "aware", "derive", 950, "Careful:__struct__/0"],
             [
               "Careless",
               "session_key",
               "token",
               "unaware",
               "derive",
               920,
               "Careless:__struct__/0"
             ]
           ]
  end
end
