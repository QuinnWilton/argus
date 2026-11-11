defmodule Argus.CoreStageTest do
  @moduledoc """
  The core stage's switch (`Argus.Core`, "The switch"): on, both
  extraction paths write the rows they write with it off, and the core
  program is what wrote the relations it publishes.
  """

  use ExUnit.Case, async: false

  alias Argus.Core

  @moduletag :flowlog
  @moduletag :tmp_dir

  @modules [
    Argus.Test.Fixtures.CallbackReceive.TimerFlush,
    Argus.Test.Fixtures.CallbackReceive.ReceiveInEach,
    Argus.Test.Fixtures.CatchShapes.NoprocOnly,
    Argus.Test.Fixtures.ClosureModule,
    Argus.Test.Fixtures.MyGenServer,
    Argus.Tsv
  ]

  # The engines started while `fun` runs.
  defp solves(fun) do
    counter = :counters.new(1, [])
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:argus, :core, :solve],
      fn _event, _measurements, _metadata, counter -> :counters.add(counter, 1, 1) end,
      counter
    )

    try do
      {fun.(), :counters.get(counter, 1)}
    after
      :telemetry.detach(id)
    end
  end

  describe "enabled?/0" do
    setup do
      before =
        {Application.fetch_env(:argus_beam, :core_stage), System.get_env("ARGUS_CORE_STAGE")}

      on_exit(fn ->
        case before do
          {{:ok, value}, _} -> Application.put_env(:argus_beam, :core_stage, value)
          {:error, _} -> Application.delete_env(:argus_beam, :core_stage)
        end

        case before do
          {_, nil} -> System.delete_env("ARGUS_CORE_STAGE")
          {_, value} -> System.put_env("ARGUS_CORE_STAGE", value)
        end
      end)
    end

    test "is the application variable, else the environment's, else off" do
      Application.delete_env(:argus_beam, :core_stage)
      System.delete_env("ARGUS_CORE_STAGE")
      refute Core.enabled?()

      System.put_env("ARGUS_CORE_STAGE", "1")
      assert Core.enabled?()
      System.put_env("ARGUS_CORE_STAGE", "0")
      refute Core.enabled?()

      Application.put_env(:argus_beam, :core_stage, true)
      assert Core.enabled?()
      System.put_env("ARGUS_CORE_STAGE", "1")
      Application.put_env(:argus_beam, :core_stage, false)
      refute Core.enabled?()
    end
  end

  test "the pipeline writes the same rows with the stage on, the core program's" do
    {{:ok, off}, 0} = solves(fn -> Argus.Pipeline.extract(@modules, core: false) end)
    {{:ok, on}, engines} = solves(fn -> Argus.Pipeline.extract(@modules, core: true) end)

    assert engines > 0
    assert Enum.sort(Map.keys(on)) == Enum.sort(Map.keys(off))

    for {relation, rows} <- off do
      assert Enum.sort(Enum.uniq(on[relation])) == Enum.sort(Enum.uniq(rows)), inspect(relation)
    end

    for relation <-
          ~w(remote_call local_call bif_call tail_call try_start closure_def receive_start)a do
      assert off[relation] != [], inspect(relation)
    end
  end

  test "the query graph writes the same facts with the stage on, the core program's",
       %{tmp_dir: dir} do
    extract = fn core? ->
      {:ok, facts} =
        Argus.Analysis.extract_facts(@modules, [:structure, :blocking],
          core: core?,
          store: Path.join(dir, "store")
        )

      on_exit(fn -> File.rm_rf(Path.dirname(facts)) end)

      for file <- File.ls!(facts), into: %{} do
        {file,
         facts |> Path.join(file) |> File.read!() |> String.split("\n", trim: true) |> Enum.sort()}
      end
    end

    {off, 0} = solves(fn -> extract.(false) end)
    {on, engines} = solves(fn -> extract.(true) end)

    assert engines > 0
    assert on == off
    assert off["remote_call.facts"] != []

    # Each is found again as it was written: the two do not mix in a store.
    assert {^off, 0} = solves(fn -> extract.(false) end)
    assert {^on, 0} = solves(fn -> extract.(true) end)
  end
end
