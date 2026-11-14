# One rule per serialized schema relation, so the module is built from
# the schema rather than spelled out.
Module.create(
  Argus.Graph.StoreRaceTest.Rules,
  quote do
    @moduledoc "Which serialized schema relations hold a row."
    use Herbrand.Rules

    include Argus.Rules.Base
    include Argus.Rules.Layer2
    include Argus.Rules.Priors
    include Argus.Rules.Project
    relation nonempty(relation: symbol)
    output nonempty

    unquote_splicing(
      for relation <- Argus.Schema.all(), relation.name not in Argus.Schema.in_process_only() do
        quote do
          rule nonempty(unquote(to_string(relation.name))), do: unquote({relation.name, [], []})
        end
      end
    )
  end,
  Macro.Env.location(__ENV__)
)

defmodule Argus.Graph.StoreRaceTest do
  @moduledoc """
  Analyses running side by side over one fresh blob store lose no
  inputs. Every solve links the store's entries for its inputs, the
  empty one above all (every relation a program has no rows for), while
  others put the same entries: a store that replaced an entry already
  there (a rename onto it) hid it from a concurrent link on APFS, and
  solves failed with `{:input_failed, file, :enoent}` at random.

  A small program reads every serialized schema relation, exercising
  the concurrent publication and linking without compiling five whole
  analyses per fixture set. The analysis rules have their own tests.
  Not async: the eight concurrent runs have the machine to themselves
  after the async tests, rather than competing with them for disk I/O.
  """

  use ExUnit.Case, async: false
  @moduletag :flowlog

  @moduletag :cache
  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  test "concurrent runs over a fresh store degrade nothing", %{tmp_dir: dir} do
    fixtures =
      for module <- Application.spec(:argus_beam, :modules),
          String.starts_with?(Atom.to_string(module), "Elixir.Argus.Test.Fixtures."),
          do: module

    sets = fixtures |> Enum.sort() |> Enum.chunk_every(4) |> Enum.take(16)
    store = Path.join(dir, "store")
    rules = Argus.Test.Rules.write!(__MODULE__.Rules, Path.join(dir, "store_race.dl"))
    priors = Enum.map(Argus.Priors.questions(), &Atom.to_string(&1.relation()))

    rounds =
      for _round <- 1..2 do
        sets
        |> Task.async_stream(
          &Argus.analyze(&1, {:custom, rules}, store: store),
          max_concurrency: 8,
          timeout: :infinity
        )
        |> Enum.map(fn {:ok, result} ->
          assert {:ok, %{"nonempty" => rows}} = result
          assert ["function_def"] in rows
          refute Enum.any?(rows, fn [relation] -> relation in priors end)
          Enum.sort(rows)
        end)
      end

    assert [cold, warm] = rounds
    assert warm == cold
  end
end
