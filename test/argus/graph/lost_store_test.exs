defmodule Argus.Graph.LostStoreTest do
  @moduledoc """
  A store that has lost what a kept manifest names (removed, or
  collected past the period it keeps a manifest's roots for) is a
  miss: the run solves again and answers as the run before it did.

  The manifest outlives the store, so the graph still holds the digest
  of every stage's outputs, and a stage's digests are valid without the
  stage having run. A solve that read a stage's rows by such a digest
  found the entry gone and failed, and every analysis of the run
  degraded with it: a run over two modules or more reported no finding
  at all, and only the run after it was right.
  """

  use ExUnit.Case, async: true

  alias Roux.Blob

  @moduletag :flowlog
  @moduletag :tmp_dir
  @moduletag timeout: 120_000

  @modules [Argus.Test.Fixtures.LeakedTaskModule, Argus.Test.Fixtures.GenServerTaskConsumer]
  @analyses [:mailbox, :races, :shutdown]

  defp run(tmp, analyses \\ @analyses) do
    paths = for module <- @modules, do: module |> :code.which() |> List.to_string()

    Argus.run_analyses(paths,
      analyses: analyses,
      priors: :off,
      store: Path.join(tmp, "store"),
      manifest: Path.join(tmp, "manifest")
    )
  end

  defp answer({:ok, %Argus.Findings{} = findings}) do
    %{
      degraded: findings.degraded,
      findings: Enum.sort(findings.findings),
      ran: findings.ran |> Enum.map(& &1.analysis) |> Enum.sort()
    }
  end

  setup %{tmp_dir: tmp} do
    first = answer(run(tmp))
    assert first.degraded == []
    assert first.findings != []
    %{first: first}
  end

  test "a store removed under its manifest is solved again in the run that finds it gone",
       %{tmp_dir: tmp, first: first} do
    File.rm_rf!(Path.join(tmp, "store"))

    assert answer(run(tmp)) == first
    assert answer(run(tmp)) == first
  end

  test "so is one analysis asked alone", %{tmp_dir: tmp, first: first} do
    File.rm_rf!(Path.join(tmp, "store"))

    alone = answer(run(tmp, [:mailbox]))
    assert alone.degraded == []
    assert alone.findings == Enum.filter(first.findings, &(&1.analysis == :mailbox))
  end

  test "a store collected past every period, its roots' too, is solved again",
       %{tmp_dir: tmp, first: first} do
    # A store's times are in seconds: the collection waits one out.
    Process.sleep(1_100)
    store = Blob.open!(Path.join(tmp, "store"), refresh: 0)
    _stats = Blob.gc(store, grace: 0, keep: 0, roots: 0)

    assert answer(run(tmp)) == first
  end
end
