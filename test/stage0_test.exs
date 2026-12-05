defmodule Argus.Stage0Test do
  @moduledoc """
  The stage-0 stratification contract.

  `call_edge` is derived once by `stage0.dl` and read by the analyses as
  facts, instead of being re-derived inside every solve. The point is not
  only to avoid recomputing one fixpoint per analysis — it is to keep the
  layer-1 bytecode relations out of each analysis's input set, so an
  incremental consumer can tell that editing a function body cannot have
  changed a supervision finding.

  These tests pin that property. If someone reintroduces a `cfg.dl`
  include into `clientlib/imports.dl`, or derives `call_edge` locally
  again, the coupling silently returns and every analysis starts
  re-solving on every edit. The assertions below fail loudly instead.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Analysis
  alias Argus.Pipeline

  @moduletag :tmp_dir

  # Relations that churn whenever any function body changes: instruction
  # indices shift, control flow is renumbered. An analysis reading these
  # can never cut off on an edit.
  @volatile_cfg_relations ~w(branch jump next label_at select_branch closure_def local_call bif_call)

  # A relation's rows as its file in a facts directory holds them.
  defp rows(facts_dir, relation),
    do: facts_dir |> Path.join("#{relation}.facts") |> File.read!() |> Argus.Tsv.decode()

  # The rows read back by field name: a file names a function by its id,
  # and the functions' given rows say which function each id is.
  defp decoded(facts_dir, relation) do
    given = :func_id__mfa__given

    %{relation => rows(facts_dir, relation), given => rows(facts_dir, given)}
    |> Argus.Facts.decode()
    |> Map.fetch!(relation)
  end

  describe "derive_stage0/2" do
    test "a fun held by a function is an edge the call graph follows", %{tmp_dir: tmp_dir} do
      [{_mod, beam}] =
        Code.compile_string("""
        defmodule Argus.Stage0Test.Refs do
          def parse(list), do: Enum.map(list, &URI.parse/1)
          def stored(opts), do: %{on_fail: Keyword.get(opts, :on_fail, &URI.decode/1)}
          def both(list), do: {URI.encode("x"), Enum.map(list, &URI.encode/1)}
        end
        """)

      path = Path.join(tmp_dir, "Elixir.Argus.Stage0Test.Refs.beam")
      File.write!(path, beam)
      facts_dir = Path.join(tmp_dir, "facts")
      {:ok, _} = Pipeline.run([path], facts_dir)
      assert :ok = Argus.FactsDir.derive_stage0(facts_dir)

      edges = MapSet.new(decoded(facts_dir, :call_edge), &{&1.caller, &1.callee})

      mod = "Argus.Stage0Test.Refs"
      assert {"#{mod}:parse/1", "URI:parse/1"} in edges
      assert {"#{mod}:both/1", "URI:encode/1"} in edges
      # Stored as a callback, not run: Keyword.get hands the default back.
      refute {"#{mod}:stored/1", "URI:decode/1"} in edges

      refs = decoded(facts_dir, :fun_ref)
      assert refs != []
      # both/1 calls URI.encode/1 itself: the call gives the edge.
      refute Enum.any?(refs, &(&1.caller == "#{mod}:both/1"))
    end

    test "an apply whose target resolved is an edge", %{tmp_dir: tmp_dir} do
      facts_dir = Path.join(tmp_dir, "facts")
      {:ok, _} = Pipeline.run([Argus.Test.Fixtures.MyGenServer], facts_dir)

      # The compiler folds every apply it can read into a direct call, so
      # the row is written by hand: what remains resolves only through
      # values the compiler did not track.
      Argus.Test.Facts.write!(facts_dir, %{
        resolved_apply:
          rows(facts_dir, :resolved_apply) ++
            [["Dispatch:run/1#7", "Dispatch:run/1", "Handler:handle/1"]]
      })

      assert :ok = Argus.FactsDir.derive_stage0(facts_dir)

      edges = decoded(facts_dir, :call_edge)
      assert %{caller: "Dispatch:run/1", callee: "Handler:handle/1"} in edges
    end

    test "writes call_edge.facts into the facts directory", %{tmp_dir: tmp_dir} do
      facts_dir = Path.join(tmp_dir, "facts")
      {:ok, _} = Pipeline.run([Argus.Test.Fixtures.MyGenServer], facts_dir)

      refute File.exists?(Path.join(facts_dir, "call_edge.facts"))
      assert :ok = Argus.FactsDir.derive_stage0(facts_dir)

      staged = Path.join(facts_dir, "call_edge.facts")
      assert File.exists?(staged)
      assert File.read!(staged) != ""
    end

    test "is idempotent — re-deriving reproduces the same content", %{tmp_dir: tmp_dir} do
      facts_dir = Path.join(tmp_dir, "facts")
      {:ok, _} = Pipeline.run([Argus.Test.Fixtures.MyGenServer], facts_dir)

      assert :ok = Argus.FactsDir.derive_stage0(facts_dir)
      first = File.read!(Path.join(facts_dir, "call_edge.facts"))

      assert :ok = Argus.FactsDir.derive_stage0(facts_dir)
      assert File.read!(Path.join(facts_dir, "call_edge.facts")) == first
    end

    test "extract/3 stages it, so run_rules never has to", %{tmp_dir: _tmp_dir} do
      assert {:ok, facts_dir} =
               Argus.FactsDir.extract([Argus.Test.Fixtures.MyGenServer], [:startup], [])

      on_exit(fn -> File.rm_rf(Path.dirname(facts_dir)) end)

      assert File.exists?(Path.join(facts_dir, "call_edge.facts"))
    end

    test "run_rules/3 derives it on demand for hand-built fact directories",
         %{tmp_dir: tmp_dir} do
      facts_dir = Path.join(tmp_dir, "facts")
      {:ok, _} = Pipeline.run([Argus.Test.Fixtures.MyGenServer], facts_dir)
      refute File.exists?(Path.join(facts_dir, "call_edge.facts"))

      assert {:ok, _results} = Argus.FactsDir.run_rules(facts_dir, :startup)
      assert File.exists?(Path.join(facts_dir, "call_edge.facts"))
    end
  end

  describe "input_relations/1" do
    test "reports the staged call graph, not its layer-1 ingredients" do
      assert {:ok, relations} = Argus.FactsDir.input_relations(:coupling)

      assert "call_edge" in relations,
             "analyses must read the staged call graph"

      refute "remote_call" in relations,
             "call_edge's ingredients belong to stage 0, not to the analysis"
    end

    test "the supervision family no longer reads volatile control-flow relations" do
      # These reason about supervision structure. Nothing about a function
      # body's control flow can change their verdict, and after
      # stratification their input sets say so — which is exactly what
      # lets an incremental driver skip them on an ordinary edit.
      for analysis <- [:coupling, :startup] do
        assert {:ok, relations} = Argus.FactsDir.input_relations(analysis)

        leaked = Enum.filter(@volatile_cfg_relations, &(&1 in relations))

        assert leaked == [],
               "#{analysis} reads volatile control-flow relations #{inspect(leaked)}; " <>
                 "the stage-0 split exists to keep them out of its input set"

        refute "instruction" in relations,
               "#{analysis} reads `instruction`, which changes on any body edit"
      end
    end

    test "input sets are genuinely resolved, not uniformly narrow" do
      # The guard above must not be vacuous. It used to be anchored on some
      # analysis still reading `instruction` — first unlinked_spawn, then
      # unsafe_task. Neither does now, so the anchor has to be something
      # else: that `input_relations/1` really discriminates between
      # analyses rather than returning something uniformly small.
      sets =
        for mod <- Analysis.builtin_analysis_modules() do
          {:ok, relations} = Argus.FactsDir.input_relations(mod.name())
          {mod.name(), relations}
        end

      # Every analysis reads something, and they do not all read the same
      # thing — so a narrow set below is a real result about that analysis.
      assert Enum.all?(sets, fn {name, rels} -> rels != [] or flunk("#{name} reads nothing") end)
      assert sets |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() > 10

      # And the spread is real: startup reads a lot, while exposure is down
      # to the few relations it actually needs (its facts and two priors,
      # lineless_schema and the tooling words every analysis reads among
      # them, call_edge too, since a module the product calls is no tooling,
      # function_kind, which says which functions a macro or the compiler
      # made, and the functions' given rows, which say what the ids in them
      # name).
      assert {_, exposure_relations} = Enum.find(sets, &(elem(&1, 0) == :exposure))
      assert length(exposure_relations) <= 15

      {_, supervision_relations} = Enum.find(sets, &(elem(&1, 0) == :startup))
      assert length(supervision_relations) > 8
    end

    @tag flowlog: false
    test "unknown analyses error rather than returning an empty set" do
      assert {:error, {:unknown_analysis, :nope}} = Argus.FactsDir.input_relations(:nope)
    end
  end
end
