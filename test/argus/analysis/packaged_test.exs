defmodule Argus.Analysis.PackageTest.Extractor do
  @moduledoc """
  An extractor of a package's own: how wide each function is, as a
  value. Its relations are declared by the rule module that reads them.
  """

  @behaviour Argus.Extractor

  alias Argus.Analysis.PackageTest

  @impl true
  def relations, do: [:width_of]

  @impl true
  def declarations,
    do: Argus.Extractor.Declarations.from_rules(PackageTest.Facts, relations())

  @impl true
  def extract(%{module: module, functions: functions}) do
    PackageTest.extracted(module)

    %{
      width_of:
        for {:function, name, arity, _entry, _instructions} <- functions do
          width = if arity > 1, do: {:wide, arity}, else: {:narrow}
          [Argus.InstrId.func_id(module, name, arity), width, Atom.to_string(name)]
        end
    }
  end
end

defmodule Argus.Analysis.PackageTest.Facts do
  @moduledoc "The extractor's relation, declared once, for the rules and for argus."
  use Herbrand.Rules

  include Argus.Rules.Types

  type width :: narrow() | wide(arity: number)
  type spelling :: subtype(symbol)

  input width_of(func: func_id, width: width, spelled: spelling)
end

defmodule Argus.Analysis.PackageTest.Wide do
  @moduledoc """
  A package's program: its extractor's facts, argus's own, and two
  options of its own (the least arity to report, and names to leave
  out).
  """
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Analysis.PackageTest.Facts

  input at_least(arity: number)
  input skipped(name: symbol)

  relation wide_function(func: func_id, arity: number)
  output wide_function

  rule wide_function(f, n) do
    width_of(func: f, width: {:wide, n})
    at_least(least)
    n >= least
    function_def(func: f, name: name)
    not skipped(name)
  end
end

defmodule Argus.Analysis.PackageTest.Analysis do
  @moduledoc """
  The package's analysis: its program (a rule module, and no file of
  argus's tree), its extractor, its options, and the prose of its
  findings.
  """

  @behaviour Argus.Analysis

  alias Argus.Analysis.PackageTest
  alias Argus.Findings

  @impl true
  def name, do: :wide

  @impl true
  def description, do: "functions of many arguments"

  @impl true
  def rules, do: PackageTest.Wide

  @impl true
  def extractors, do: [PackageTest.Extractor]

  @impl true
  def inputs, do: %{at_least: [[2]], skipped: []}

  @impl true
  def output_relations do
    [
      %{
        name: :wide_function,
        fields: [{:func, :func_id, "the function"}, {:arity, :number, "its arity"}],
        doc: "A function of many arguments."
      }
    ]
  end

  @impl true
  def finding(:wide_function, [func, arity]) do
    Findings.new(:warning, "Wide function", "#{func} takes #{arity} arguments.",
      at: Findings.at_func(func)
    )
  end
end

defmodule Argus.Analysis.PackageTest.FromProject do
  @moduledoc """
  The package's analysis with rows read from the project the run
  analyzes (`project_inputs/1`): it tells the test that asked which project it
  was handed.
  """

  @behaviour Argus.Analysis

  alias Argus.Analysis.PackageTest.Analysis

  @impl true
  def name, do: :wide_from_project

  @impl true
  def description, do: "functions of many arguments, by the project's rows"

  @impl true
  def rules, do: Analysis.rules()

  @impl true
  def extractors, do: Analysis.extractors()

  @impl true
  def project_inputs(project) do
    case :persistent_term.get({__MODULE__, :asker}, nil) do
      nil -> :ok
      pid -> send(pid, {:inputs, project})
    end

    %{at_least: [[2]], skipped: []}
  end

  @impl true
  def output_relations, do: Analysis.output_relations()

  @impl true
  def finding(relation, row), do: Analysis.finding(relation, row)
end

defmodule Argus.Analysis.PackageTest.Two do
  @moduledoc """
  A package of two programs whose inputs differ: `Wide` declares
  `at_least` and `skipped`, the suite's package's `at_least` alone.
  `misspelt:` names a relation neither declares, and `rows:` answers
  what is no map.
  """

  @behaviour Argus.Package

  @impl true
  def analyses(options) do
    _ = options!(options)
    [Argus.Analysis.PackageTest.Analysis, Argus.Test.Package.Shapes]
  end

  @impl true
  def inputs(options) do
    options = options!(options)
    skipped = for name <- options[:skip], do: [Atom.to_string(name)]

    cond do
      options[:rows] == :none -> []
      options[:misspelt] -> %{at_least: [[options[:least]]], skiped: skipped}
      true -> %{at_least: [[options[:least]]], skipped: skipped}
    end
  end

  defp options!(options),
    do: Keyword.validate!(options, least: 3, skip: [], misspelt: false, rows: :map)
end

defmodule Argus.Analysis.PackageTest.Exits do
  @moduledoc "The same analysis under another name, whose builder exits on a row."

  @behaviour Argus.Analysis

  alias Argus.Analysis.PackageTest

  @impl true
  def name, do: :wide_exits

  @impl true
  def description, do: "a builder that exits"

  @impl true
  defdelegate rules, to: PackageTest.Analysis

  @impl true
  defdelegate extractors, to: PackageTest.Analysis

  @impl true
  defdelegate inputs, to: PackageTest.Analysis

  @impl true
  defdelegate output_relations, to: PackageTest.Analysis

  @impl true
  def finding(:wide_function, _row), do: exit(:gone)
end

defmodule Argus.Analysis.PackageTest.OddKind do
  @moduledoc "The same analysis under another name, whose `kind/2` raises what nobody expects."

  @behaviour Argus.Analysis

  alias Argus.Analysis.PackageTest

  @impl true
  def name, do: :wide_odd_kind

  @impl true
  def description, do: "a kind that raises"

  @impl true
  defdelegate rules, to: PackageTest.Analysis

  @impl true
  defdelegate extractors, to: PackageTest.Analysis

  @impl true
  defdelegate inputs, to: PackageTest.Analysis

  @impl true
  defdelegate output_relations, to: PackageTest.Analysis

  @impl true
  defdelegate finding(relation, row), to: PackageTest.Analysis

  @impl true
  def kind(:wide_function, row), do: raise(KeyError, key: :width, term: row)
end

defmodule Argus.Analysis.PackageTest.Unwritten do
  @moduledoc "An analysis whose program cannot be written: it names no rule module."

  @behaviour Argus.Analysis

  @impl true
  def name, do: :unwritten

  @impl true
  def description, do: "an analysis with no program"

  @impl true
  def rules, do: String

  @impl true
  def extractors, do: []

  @impl true
  def output_relations, do: []
end

defmodule Argus.Analysis.PackageTest.Raises do
  @moduledoc "An analysis whose builder raises on the rows of one kind."

  @behaviour Argus.Analysis

  alias Argus.Test.Package

  @impl true
  def name, do: :raises

  @impl true
  def description, do: "raises on a nullary function"

  @impl true
  defdelegate rules, to: Package.Shapes

  @impl true
  defdelegate extractors, to: Package.Shapes

  @impl true
  defdelegate inputs, to: Package.Shapes

  @impl true
  defdelegate output_relations, to: Package.Shapes

  @impl true
  def finding(:shape, [_func, "nullary", _arity]), do: raise("no prose for a nullary function")
  def finding(:shape, row), do: Package.Shapes.finding(:shape, row)
end

defmodule Argus.Analysis.PackageTest.Named do
  @moduledoc "An analysis that takes the name of one of argus's own."

  @behaviour Argus.Analysis

  @impl true
  def name, do: :mailbox

  @impl true
  def description, do: "not the mailbox analysis"

  @impl true
  def rules, do: Argus.Analysis.PackageTest.Wide

  @impl true
  def extractors, do: []

  @impl true
  def output_relations, do: []
end

defmodule Argus.Analysis.PackageTest.Unbuilt do
  @moduledoc "An analysis that declares the names it reports under, and has no builder."

  @behaviour Argus.Analysis

  @impl true
  def name, do: :unbuilt

  @impl true
  def description, do: "names without a builder"

  @impl true
  def analyses(_options), do: [unbuilt_wide: [doc: "wide"], unbuilt_narrow: [doc: "narrow"]]

  @impl true
  def rules, do: Argus.Analysis.PackageTest.Wide

  @impl true
  def extractors, do: []

  @impl true
  def output_relations, do: []
end

defmodule Argus.Analysis.PackageTest do
  @moduledoc """
  A package that brings an extractor and options with its rule module:
  `extractors:` and `inputs:` of `Argus.analyze/3`, through the query
  graph.
  """

  use ExUnit.Case, async: true

  alias Argus.Analysis
  alias Argus.Analysis.Catalog
  alias Argus.Extractor.Declarations
  alias Argus.Findings.Build
  alias Argus.Test.Fixtures.PidFlow
  alias Argus.Test.Package
  alias Argus.Test.Projects

  doctest Argus.Analysis.Packaged
  doctest Argus.Package

  @moduletag :flowlog
  @moduletag :tmp_dir

  @modules [PidFlow.Hub, PidFlow.Listener]
  @rules {:rules, __MODULE__.Wide}
  @extractors [__MODULE__.Extractor]

  @doc "Counts a module the extractor was run over, for the test that asks."
  @spec extracted(module()) :: :ok
  def extracted(module) do
    case :persistent_term.get({__MODULE__, :extracted}, nil) do
      nil -> :ok
      counter -> :counters.add(counter, 1, if(module in @modules, do: 1, else: 0))
    end
  end

  # The functions of the modules: their IDs, names and arities, from
  # argus's own facts.
  defp functions do
    {:ok, facts} = Argus.Pipeline.extract(@modules, extractors: [])

    for [_func, mod, name, arity, _exported] <- facts.function_def,
        do: {"#{mod}:#{name}/#{arity}", name, String.to_integer(arity)}
  end

  defp wide(least, skipped) do
    for({func, name, arity} <- functions(), arity >= max(least, 2), name not in skipped) do
      [func, arity]
    end
    |> Enum.sort()
  end

  # The rows as text orders them: the graph answers them in the order of
  # the functions' ids.
  defp analyze(inputs, opts \\ []) do
    with {:ok, rows} <-
           Argus.analyze(@modules, @rules, [extractors: @extractors, inputs: inputs] ++ opts) do
      {:ok, sorted(rows)}
    end
  end

  defp sorted(rows), do: Map.new(rows, fn {name, rows} -> {name, Enum.sort(rows)} end)

  test "the extractor's facts and the options reach the rules, through the graph" do
    assert [_ | _] = expected = wide(2, [])
    assert analyze(%{at_least: [[2]], skipped: []}) == {:ok, %{"wide_function" => expected}}

    # Other rows are another program: nothing is answered from the first.
    {_func, name, _arity} = Enum.find(functions(), fn {_func, _name, arity} -> arity >= 2 end)
    assert wide(2, [name]) != expected

    assert analyze(%{"at_least" => [[2]], "skipped" => [[name]]}) ==
             {:ok, %{"wide_function" => wide(2, [name])}}

    assert wide(3, []) != expected
    assert analyze(%{at_least: [[3]], skipped: []}) == {:ok, %{"wide_function" => wide(3, [])}}
  end

  test "an analysis names its program as a rule module, as a built-in does, and no file" do
    callbacks = Argus.Analysis.behaviour_info(:callbacks)
    assert {:rules, 0} in callbacks
    refute {:rules, 0} in Argus.Analysis.behaviour_info(:optional_callbacks)
    refute {:rules_file, 0} in callbacks

    # One way for every analysis: a built-in's rule module is an entry
    # of the shipped tree, and a package's is the package's own.
    for builtin <- Argus.Analysis.builtin_analysis_modules() do
      assert builtin.rules() in Argus.Rules.analyses()
      refute Argus.Analysis.Packaged.package?(builtin)
    end

    assert Argus.Analysis.Packaged.package?(__MODULE__.Analysis)
    refute __MODULE__.Analysis.rules() in Argus.Rules.entries()

    assert {:ok, rows} = analyze(%{at_least: [[2]], skipped: []})
    findings = Argus.Findings.build(__MODULE__.Analysis, rows)

    found =
      for %{mfa: {module, name, arity}} = finding <- findings,
          do: {finding.analysis, finding.kind, Argus.InstrId.func_id(module, name, arity)}

    assert Enum.sort(found) ==
             for([func, _arity] <- wide(2, []), do: {:wide, "wide_function", func})
  end

  test "findings built from the rows are placed, with no facts directory", %{tmp_dir: dir} do
    store = Path.join(dir, "store")
    assert {:ok, rows} = analyze(%{at_least: [[2]], skipped: []}, store: store)

    outside = %{"wide_function" => [["Elsewhere.Module:run/3", 3]]}

    findings =
      Argus.Findings.build(__MODULE__.Analysis, rows) ++
        Argus.Findings.build(__MODULE__.Analysis, outside)

    assert {:ok, located} = Argus.locate(@modules, findings, store: store)
    assert Enum.map(located, & &1.finding) == findings

    # Where each function starts, as the facts' own lines say.
    {:ok, facts} = Argus.Pipeline.extract(@modules, extractors: [])
    lines = Argus.Lines.from_facts(facts)

    {[elsewhere], placed} = Enum.split_with(located, &(&1.file == nil))
    assert elsewhere.finding.mfa == {Elsewhere.Module, :run, 3}
    assert elsewhere.line == nil
    assert [_ | _] = placed

    for %Argus.Located{finding: %{mfa: {module, _name, _arity} = mfa}} = place <- placed do
      assert place.file == List.to_string(module.module_info(:compile)[:source])
      assert place.line == Argus.Lines.resolve(lines, mfa)
      assert place.line > 1
    end

    # As `run_analyses/2` returns a finding: its place written into it.
    finding = placed |> hd() |> Argus.Located.refine() |> Argus.Located.to_finding()
    assert finding.file == hd(placed).file
    assert is_integer(finding.line)
  end

  describe "the package's analysis module, named where a run names its analyses" do
    # The functions a finding of the analysis names.
    defp reported(findings) do
      for(%{analysis: :wide, mfa: {m, f, a}} <- findings, do: Argus.InstrId.func_id(m, f, a))
      |> Enum.sort()
    end

    defp funcs(rows), do: Enum.map(rows, &hd/1)

    test "run_analyses/2 answers its findings, placed, beside a built-in's", %{tmp_dir: dir} do
      store = Path.join(dir, "store")

      assert {:ok, found} =
               Argus.run_analyses(@modules,
                 analyses: [:structure, __MODULE__.Analysis],
                 store: store
               )

      assert found.degraded == []
      assert Enum.sort(for entry <- found.ran, do: entry.analysis) == [:structure, :wide]
      assert [_ | _] = funcs(wide(2, []))
      assert reported(found.findings) == funcs(wide(2, []))

      {:ok, facts} = Argus.Pipeline.extract(@modules, extractors: [])
      lines = Argus.Lines.from_facts(facts)

      for %{analysis: :wide, mfa: {module, _, _} = mfa} = finding <- found.findings do
        assert finding.kind == "wide_function"
        assert finding.file == List.to_string(module.module_info(:compile)[:source])
        assert finding.line == Argus.Lines.resolve(lines, mfa)
      end

      # Its options, replaced by relation where it is named.
      assert wide(3, []) != wide(2, [])

      assert {:ok, fewer} =
               Argus.run_analyses(@modules,
                 analyses: [{__MODULE__.Analysis, inputs: %{at_least: [[3]]}}],
                 store: store
               )

      assert reported(fewer.findings) == funcs(wide(3, []))
    end

    # A relation's name is read from the rule modules as compiled, so a
    # misspelt one is refused where the module is selected, with the
    # module, the name as written and the input it resembles. It was
    # found where the program is linked, in the run, as an analysis
    # that reported nothing.
    test "rows for a relation its program does not declare are refused where it is named" do
      spec = {__MODULE__.Analysis, inputs: %{at_lest: [[3]]}}

      error =
        assert_raise ArgumentError, fn ->
          Argus.run_analyses(@modules, analyses: [:structure, spec])
        end

      assert error.message =~ inspect(__MODULE__.Analysis)
      assert error.message =~ "gives rows to `at_lest`, which is no input of the program"
      assert error.message =~ "did you mean `at_least`?"
      assert error.message =~ "(its inputs are `at_least`, `skipped`)"

      error =
        assert_raise Argus.ConfigError, ~r/`at_lest`/, fn ->
          Argus.Config.load(analyses: [:structure, spec])
        end

      assert error.key == [:analyses, __MODULE__.Analysis]
      assert error.message =~ "did you mean `at_least`?"

      # A name near none of the inputs is answered all of them, and a
      # relation of argus's own facts is still said to be argus's.
      far =
        assert_raise ArgumentError, fn ->
          Analysis.Packaged.given({__MODULE__.Analysis, inputs: %{threshold: [[3]]}})
        end

      assert far.message =~ "whose inputs are `at_least`, `skipped`"
      refute far.message =~ "did you mean"

      assert_raise ArgumentError, ~r/`function_def` is a relation of argus's facts/, fn ->
        Analysis.Packaged.given({__MODULE__.Analysis, inputs: %{function_def: []}})
      end
    end

    test "rows read from the project are read by the run, which hands it the project, and by no configuration",
         %{tmp_dir: dir} do
      :persistent_term.put({__MODULE__.FromProject, :asker}, self())
      on_exit(fn -> :persistent_term.erase({__MODULE__.FromProject, :asker}) end)

      config = Argus.Config.load(analyses: [:structure, __MODULE__.FromProject])
      assert :wide_from_project in config.analyses
      refute_received {:inputs, _}

      assert {:ok, found} =
               Argus.run_analyses(@modules,
                 analyses: [__MODULE__.FromProject],
                 store: Path.join(dir, "store")
               )

      root = File.cwd!()
      assert_received {:inputs, %{root: ^root}}
      refute_received {:inputs, _}

      assert Enum.any?(found.findings, &(&1.analysis == :wide_from_project))
    end

    test "the inputs of its own are read from its rule modules, with nothing linked" do
      # The extractor's relation and argus's facts are inputs of the
      # linked program and none of the module's own.
      assert Analysis.Packaged.own_inputs(__MODULE__.Analysis) == ["at_least", "skipped"]
      assert Analysis.Packaged.own_inputs(Package.Shapes) == ["at_least"]
      assert Analysis.Packaged.own_inputs(__MODULE__.Unwritten) == :unknown
    end

    # Whatever an analysis's own code does on a row, it costs that
    # analysis and no other: an exit as a raise does, and a `kind/2`
    # that raises costs only the kind's own words.
    test "a builder that exits, and a kind that raises, cost no other analysis its report",
         %{tmp_dir: dir} do
      assert {:ok, found} =
               Argus.run_analyses(@modules,
                 analyses: [__MODULE__.Analysis, __MODULE__.Exits, __MODULE__.OddKind],
                 store: Path.join(dir, "store")
               )

      assert [%{analysis: :wide_exits, detail: detail}] = found.degraded
      assert detail =~ "exit"
      assert detail =~ ":gone"

      wide = for %{analysis: :wide} = finding <- found.findings, do: finding.mfa
      odd = for %{analysis: :wide_odd_kind} = finding <- found.findings, do: finding
      assert wide != []
      assert Enum.map(odd, & &1.mfa) == wide
      assert Enum.all?(odd, &(&1.kind == "wide_function"))
    end

    test "analyze/3 answers its rows, with its extractors and its inputs" do
      assert {:ok, rows} = Argus.analyze(@modules, __MODULE__.Analysis)
      assert sorted(rows)["wide_function"] == wide(2, [])

      assert {:ok, rows} =
               Argus.analyze(@modules, __MODULE__.Analysis, inputs: %{at_least: [[3]]})

      assert sorted(rows)["wide_function"] == wide(3, [])

      assert_raise ArgumentError, ~r/names its own extractors/, fn ->
        Argus.analyze(@modules, __MODULE__.Analysis, extractors: @extractors)
      end
    end

    test "one that cannot stand beside argus's own is refused, saying why" do
      assert_raise ArgumentError, ~r/is named :mailbox, which is one of argus's own/, fn ->
        Argus.run_analyses(@modules, analyses: [__MODULE__.Named])
      end

      assert_raise ArgumentError, ~r/unknown keys \[:rows\]/, fn ->
        Argus.run_analyses(@modules, analyses: [{__MODULE__.Analysis, rows: %{}}])
      end

      assert_raise ArgumentError, ~r/`function_def` is a relation of argus's facts/, fn ->
        Argus.run_analyses(@modules,
          analyses: [{__MODULE__.Analysis, inputs: %{function_def: []}}]
        )
      end

      # Names declared and no builder to say which a row is reported
      # under: refused here, where every row would otherwise fail.
      assert_raise ArgumentError,
                   ~r/declares the names it reports under.*has no `finding\/2`/s,
                   fn ->
                     Argus.run_analyses(@modules, analyses: [__MODULE__.Unbuilt])
                   end

      assert_raise Argus.ConfigError, ~r/has no `finding\/2`/, fn ->
        Argus.Config.load(analyses: [__MODULE__.Unbuilt])
      end

      # A module that is no analysis is a name nobody has.
      assert Argus.run_analyses(@modules, analyses: [String]) ==
               {:error, {:unknown_analysis, String}}
    end

    test "a project's configuration names it, and its name where a name goes" do
      config =
        Argus.Config.load(
          analyses: [:structure, {__MODULE__.Analysis, inputs: %{at_least: [[3]]}}],
          severity: [wide: :error],
          ignore: [findings: [{:wide, __MODULE__}]]
        )

      assert config.analyses == [:structure, :wide]

      assert config.packaged == %{
               wide: %{
                 spec: {__MODULE__.Analysis, inputs: %{at_least: [[3]]}},
                 names: [%{name: :wide, doc: "functions of many arguments", default: true}]
               }
             }

      assert config.severity == %{wide: :error}
      assert [%{analyses: [:wide]}] = config.ignore_findings

      # The command line selects it by that name.
      assert Argus.Config.analyses([:wide, :mailbox], :cli, config.packaged) == [:wide, :mailbox]

      assert_raise Argus.ConfigError, ~r/unknown analyses/, fn ->
        Argus.Config.analyses([:wide], :cli)
      end

      assert_raise Argus.ConfigError, ~r/is named :mailbox, which is one of argus's own/, fn ->
        Argus.Config.load(analyses: [__MODULE__.Named])
      end

      assert_raise Argus.ConfigError,
                   ~r/takes `inputs:` \(rows by relation\), `options:` \(a keyword list\) and nothing else/,
                   fn ->
                     Argus.Config.load(analyses: [{__MODULE__.Analysis, rows: %{}}])
                   end

      assert_raise Argus.ConfigError, ~r/severity names unknown analysis/, fn ->
        Argus.Config.load(analyses: [:structure], severity: [wide: :error])
      end
    end
  end

  describe "the program of several analyses" do
    @doc false
    def written(_event, _measurements, metadata, {pid, root}) do
      if Path.expand(metadata.store) == root, do: send(pid, {:written, metadata})
      :ok
    end

    # The programs written under `store` while `fun` runs, each as
    # `{rule module, lowered?}`: every write says which it did
    # (`Argus.Analysis.Catalog.written/3`).
    defp writes(store, fun) do
      id = {__MODULE__, make_ref()}
      target = {self(), Path.expand(store)}
      :ok = :telemetry.attach(id, [:argus, :program, :written], &__MODULE__.written/4, target)

      try do
        {fun.(), drain([])}
      after
        :telemetry.detach(id)
      end
    end

    defp drain(seen) do
      receive do
        {:written, %{module: module, lowered?: lowered?}} -> drain([{module, lowered?} | seen])
      after
        0 -> Enum.reverse(seen)
      end
    end

    test "is written once for them all, and by no warm run", %{tmp_dir: dir} do
      store = Path.join(dir, "store")
      analyses = [Package.Shapes, :structure, Package.Arities]
      run = fn -> Argus.run_analyses(@modules, analyses: analyses, store: store) end

      # Cold: one link and one lowering for the two analyses.
      assert {{:ok, cold}, [{Package.Rules, true}]} = writes(store, run)
      assert cold.degraded == []

      assert Enum.sort(for entry <- cold.ran, do: entry.analysis) == [
               :arities,
               :shapes,
               :structure
             ]

      # What an analysis cost says what its program cost: the first
      # that names the program, and no other.
      by_name = Map.new(cold.ran, &{&1.analysis, &1})
      assert by_name.shapes.load_ms <= by_name.shapes.duration_ms
      assert by_name.arities.load_ms == 0
      assert by_name.structure.load_ms == 0

      # Warm: found where it was written, and lowered by no one.
      assert {{:ok, warm}, [{Package.Rules, false}]} = writes(store, run)
      assert warm.findings == cold.findings

      # Other rows are another program, written once and then found.
      other = [{Package.Shapes, inputs: %{at_least: [[2]]}}]
      rerun = fn -> Argus.run_analyses(@modules, analyses: other, store: store) end
      assert {{:ok, _}, [{Package.Rules, true}]} = writes(store, rerun)
      assert {{:ok, _}, [{Package.Rules, false}]} = writes(store, rerun)
    end

    test "is loaded once by the analyses that share it", %{tmp_dir: dir} do
      store = Path.join(dir, "store")
      # Two over one program, and one over another.
      specs = [Package.Shapes, Package.Arities, __MODULE__.Analysis]

      {loaded, written} =
        writes(store, fn -> Analysis.Packaged.load_each(specs, store: store) end)

      assert [{:ok, shapes}, {:ok, arities}, {:ok, other}] = loaded
      assert shapes.program == arities.program
      assert other.program != shapes.program
      assert arities.load_us == 0
      assert written == [{Package.Rules, true}, {__MODULE__.Wide, true}]
    end

    test "is written again once the store has collected it", %{tmp_dir: dir} do
      store = Path.join(dir, "store")
      write = fn -> Catalog.written({:rules, Package.Rules}, nil, store: store) end

      assert {{:ok, {:dl, path}}, [{Package.Rules, true}]} = writes(store, write)
      assert {{:ok, {:dl, ^path}}, [{Package.Rules, false}]} = writes(store, write)

      File.rm_rf!(Path.dirname(path))
      assert {{:ok, {:dl, ^path}}, [{Package.Rules, true}]} = writes(store, write)
      assert File.regular?(path)
    end

    # A rule module of this test's own, compiled with `arity` in its
    # one rule: the same name, and another digest for another arity.
    defp compile_moving(arity) do
      module = Argus.Analysis.PackageTest.Moving
      :code.purge(module)
      :code.delete(module)

      Code.compile_string("""
      defmodule Argus.Analysis.PackageTest.Moving do
        use Herbrand.Rules

        include Argus.Rules.Clientlib.Imports

        relation moving(func: func_id)
        output moving

        rule moving(f) do
          function_def(func: f, arity: #{arity})
        end
      end
      """)

      module
    end

    test "is written again when the rule module is edited, and found when it is not", %{
      tmp_dir: dir
    } do
      store = Path.join(dir, "store")
      module = compile_moving(0)
      write = fn -> Catalog.written({:rules, module}, nil, store: store) end

      assert {{:ok, {:dl, first}}, [{^module, true}]} = writes(store, write)

      # Compiled again as it was: the same module to the store.
      ^module = compile_moving(0)
      assert {{:ok, {:dl, ^first}}, [{^module, false}]} = writes(store, write)

      # Edited: another program, lowered; and the first again, found.
      ^module = compile_moving(1)
      assert {{:ok, {:dl, second}}, [{^module, true}]} = writes(store, write)
      assert second != first

      ^module = compile_moving(0)
      assert {{:ok, {:dl, ^first}}, [{^module, false}]} = writes(store, write)
    end
  end

  describe "a module that reports under several names" do
    defmodule Declines do
      @moduledoc "A module whose builder answers nothing for the rows of one kind."
      @behaviour Argus.Analysis

      @impl true
      def name, do: :declines

      @impl true
      def description, do: "answers nil"

      @impl true
      def rules, do: Package.Rules

      @impl true
      def extractors, do: []

      @impl true
      defdelegate inputs, to: Package.Shapes

      @impl true
      defdelegate output_relations, to: Package.Shapes

      @impl true
      def finding(:shape, [_func, "wide", _arity] = row), do: Package.Shapes.finding(:shape, row)
      def finding(:shape, _row), do: nil
    end

    defmodule Stray do
      @moduledoc "A module that reports the rows of one kind under a name it does not declare."
      @behaviour Argus.Analysis

      @impl true
      def name, do: :stray

      @impl true
      def description, do: "declares one name of two"

      @impl true
      def analyses(_options), do: [stray_wide: [doc: "wide functions"]]

      @impl true
      def rules, do: Package.Rules

      @impl true
      def extractors, do: []

      @impl true
      defdelegate inputs, to: Package.Shapes

      @impl true
      defdelegate output_relations, to: Package.Shapes

      @impl true
      def finding(:shape, [_func, kind, _arity] = row),
        do: {String.to_atom("stray_" <> kind), Package.Shapes.finding(:shape, row)}
    end

    defp by_function(findings),
      do: findings |> Enum.map(&{&1.mfa, &1.kind, &1.title, &1.line}) |> Enum.sort()

    test "is one program, its rows each under the name of its kind", %{tmp_dir: dir} do
      store = Path.join(dir, "store")
      analyses = [Package.Kinds, Package.Shapes]

      assert {{:ok, found}, [{Package.Rules, true}]} =
               writes(store, fn ->
                 Argus.run_analyses(@modules, analyses: analyses, store: store)
               end)

      assert found.degraded == []
      of = fn name -> Enum.filter(found.findings, &(&1.analysis == name)) end

      assert [_ | _] = wide = of.(:wide_shapes)
      assert [_ | _] = nullary = of.(:nullary_shapes)
      assert Enum.all?(wide, &(&1.kind == "shape/wide"))
      assert Enum.all?(nullary, &(&1.kind == "shape/nullary"))

      # Every row is under one name: the two are the whole relation's
      # findings, each once, at the same lines.
      assert by_function(wide ++ nullary) == by_function(of.(:shapes))

      # Each name has its own entry, with its own findings counted, and
      # the module's own name has none: no row was left without one.
      ran = Map.new(found.ran, &{&1.analysis, &1})
      assert Enum.sort(Map.keys(ran)) == [:nullary_shapes, :shapes, :wide_shapes]
      assert ran.wide_shapes.finding_count == length(wide)
      assert ran.nullary_shapes.finding_count == length(nullary)
    end

    test "a name the run does not ask for is left out after the build", %{tmp_dir: dir} do
      store = Path.join(dir, "store")
      run = fn analyses -> Argus.run_analyses(@modules, analyses: analyses, store: store) end

      assert {:ok, both} = run.([Package.Kinds])
      assert {:ok, one} = run.([{Package.Kinds, options: [optional: [:wide_shapes]]}])

      assert Enum.map(one.ran, & &1.analysis) == [:nullary_shapes]
      assert one.degraded == []
      assert [_ | _] = one.findings
      assert one.findings == Enum.filter(both.findings, &(&1.analysis == :nullary_shapes))

      # The module's own name stands for the names that are default.
      config = Argus.Config.load(analyses: [Package.Kinds])
      assert Argus.Config.analyses([:shape_kinds], :cli, config.packaged) == config.analyses
      assert config.analyses == [:wide_shapes, :nullary_shapes]
    end

    test "a finding is built under the name its builder answers" do
      rows = %{
        "shape" => [["Mod:run/3", "wide", 3], ["Mod:stop/0", "nullary", 0]]
      }

      assert [
               %{analysis: :nullary_shapes, kind: "shape/nullary", mfa: {Mod, :stop, 0}},
               %{analysis: :wide_shapes, kind: "shape/wide", mfa: {Mod, :run, 3}}
             ] = Enum.sort_by(Argus.Findings.build(Package.Kinds, rows), & &1.analysis)

      # `nil` for a row is the builder's fault: the row is shown raw
      # under the module's name, the failure says what to answer, and
      # the other row is built.
      assert {findings, [failure]} = Build.build(Declines, rows)
      assert [built] = Enum.filter(findings, &(&1.mfa == {Mod, :run, 3}))
      assert [raw] = findings -- [built]

      assert built.kind == "shape"
      assert raw.mfa == {Mod, :stop, 0}
      assert raw.analysis == :declines
      assert %{relation: :shape, exception: %ArgumentError{}} = failure
      assert Exception.message(failure.exception) =~ "answered nil"
    end

    test "a finding for a name the module does not declare is a fault of its row" do
      rows = %{
        "shape" => [["Mod:run/3", "wide", 3], ["Mod:stop/0", "nullary", 0]]
      }

      assert {findings, [failure]} = Build.build(Stray, rows)

      # The row is reported once, raw, under the module's own name, and
      # never under the name nobody declared.
      assert [declared, raw] = Enum.sort_by(findings, & &1.analysis, :desc)
      assert %{analysis: :stray_wide, mfa: {Mod, :run, 3}} = declared
      assert %{analysis: :stray, mfa: {Mod, :stop, 0}} = raw
      assert %{relation: :shape, row: ["Mod:stop/0", "nullary", 0]} = failure
      assert Exception.message(failure.exception) =~ ":stray_nullary"

      # The names a run declares are the ones a build holds to.
      assert {[_, _], []} =
               Build.build(Stray, rows, Argus.Sites.spelled(), [
                 :stray_wide,
                 :stray_nullary
               ])
    end

    test "a run says which module left a row without a name, and reports the row", %{
      tmp_dir: dir
    } do
      store = Path.join(dir, "store")
      assert {:ok, found} = Argus.run_analyses(@modules, analyses: [Stray], store: store)
      assert {:ok, whole} = Argus.run_analyses(@modules, analyses: [Package.Kinds], store: store)

      # Under the module's own name: a degradation, an entry of its own
      # and the rows, each once.
      assert [%{analysis: :stray, reason: {:finding_builder_crashed, %ArgumentError{}}}] =
               found.degraded

      assert Enum.map(found.ran, & &1.analysis) == [:stray_wide, :stray]
      of = fn found, name -> Enum.filter(found.findings, &(&1.analysis == name)) end

      assert [_ | _] = raw = of.(found, :stray)

      assert Enum.sort(Enum.map(raw, & &1.mfa)) ==
               Enum.sort(Enum.map(of.(whole, :nullary_shapes), & &1.mfa))

      assert Enum.sort(Enum.map(of.(found, :stray_wide), & &1.mfa)) ==
               Enum.sort(Enum.map(of.(whole, :wide_shapes), & &1.mfa))

      assert length(found.findings) == length(whole.findings)

      # Its name is taken where an analysis's is, for all its names.
      config = Argus.Config.load(analyses: [Stray], severity: [stray: :error])
      assert config.severity == %{stray: :error, stray_wide: :error}
    end

    defmodule Refused do
      @moduledoc "A module that declares what the test says it does."
      @behaviour Argus.Analysis

      @impl true
      def name, do: :refused

      @impl true
      def description, do: "declares what it should not"

      @impl true
      def analyses(_options), do: Process.get({__MODULE__, :declared})

      @impl true
      def rules, do: Package.Rules

      @impl true
      def extractors, do: []

      @impl true
      def output_relations, do: []
    end

    test "a declaration a run cannot keep is refused where the module is named" do
      for {declared, message} <- [
            {[], ~r/and at least one/},
            {[:plain], ~r/each `\{name, opts\}`/},
            {[plain: [severity: :error]], ~r/each `\{name, opts\}`/},
            {[plain: [], plain: []], ~r/declares a name twice: \[:plain\]/},
            {[refused: []], ~r/declares :refused, which is its own name/},
            {[mailbox: []], ~r/declares :mailbox, which is one of argus's own/},
            {[default: []], ~r/declares :default, which is a set of argus's/},
            # Well formed, and nothing to say which name a row goes under.
            {[plain: []], ~r/has no `finding\/2`/}
          ] do
        Process.put({Refused, :declared}, declared)
        assert_raise ArgumentError, message, fn -> Analysis.Packaged.declared!(Refused) end
        assert_raise Argus.ConfigError, message, fn -> Argus.Config.load(analyses: [Refused]) end
      end
    end
  end

  describe "a package named once, with its user's options" do
    test "is its analysis modules, each given the rows the options mean", %{tmp_dir: dir} do
      assert Argus.Package.package?(Package)
      refute Argus.Package.package?(Package.Kinds)
      refute Analysis.Packaged.package?(Package)

      assert Argus.Package.analyses(Package) == [{Package.Kinds, inputs: %{at_least: [[3]]}}]

      store = Path.join(dir, "store")
      run = fn analyses -> Argus.run_analyses(@modules, analyses: analyses, store: store) end

      # One program for the package, whatever its options.
      assert {{:ok, found}, [{Package.Rules, true}]} = writes(store, fn -> run.([Package]) end)

      assert Enum.sort(for entry <- found.ran, do: entry.analysis) == [
               :nullary_shapes,
               :wide_shapes
             ]

      assert {{:ok, wider}, [{Package.Rules, true}]} =
               writes(store, fn -> run.([{Package, wide_from: 2}]) end)

      wide = fn found -> Enum.count(found.findings, &(&1.analysis == :wide_shapes)) end
      assert wide.(wider) > wide.(found)
      assert wide.(found) > 0
    end

    test "each of its modules is given the rows of the inputs its own program declares" do
      # One relation both programs declare, and one only the first does.
      assert Argus.Package.analyses({__MODULE__.Two, least: 4, skip: [:init]}) == [
               {__MODULE__.Analysis,
                inputs: %{at_least: [[4]], skipped: [["init"]]},
                options: [least: 4, skip: [:init]]},
               {Package.Shapes, inputs: %{at_least: [[4]]}, options: [least: 4, skip: [:init]]}
             ]

      assert {:ok, found} = Argus.run_analyses(@modules, analyses: [{__MODULE__.Two, least: 2}])
      assert found.degraded == []
      assert Enum.sort(for entry <- found.ran, do: entry.analysis) == [:shapes, :wide]
    end

    test "a relation its inputs name that none of its programs declares is refused" do
      error =
        assert_raise ArgumentError, fn ->
          Argus.Package.analyses({__MODULE__.Two, misspelt: true})
        end

      assert error.message =~ "#{inspect(__MODULE__.Two)}.inputs/1 gives rows to `skiped`"
      assert error.message =~ "did you mean `skipped`?"
      assert error.message =~ "(its inputs are `at_least`, `skipped`)"
      assert error.message =~ inspect(Package.Shapes)

      # Where the package is selected: a configuration's error at its
      # entry, before anything runs.
      error =
        assert_raise Argus.ConfigError, ~r/`skiped`/, fn ->
          Argus.Config.load(analyses: [:default, {__MODULE__.Two, misspelt: true}])
        end

      assert error.key == [:analyses, __MODULE__.Two]
      assert error.message =~ "at: :argus → :analyses → #{inspect(__MODULE__.Two)}"

      assert_raise ArgumentError, ~r/`skiped`/, fn ->
        Argus.run_analyses(@modules, analyses: [{__MODULE__.Two, misspelt: true}])
      end

      assert_raise ArgumentError, ~r/answers rows by relation/, fn ->
        Argus.Package.analyses({__MODULE__.Two, rows: :none})
      end
    end

    test "refuses options it does not take, where it is named" do
      assert_raise ArgumentError, ~r/unknown keys \[:wide\]/, fn ->
        Argus.run_analyses(@modules, analyses: [{Package, wide: 2}])
      end

      # A configuration says whose refusal it is, and where the entry
      # is among the analyses it names.
      error =
        assert_raise Argus.ConfigError, ~r/unknown keys \[:wide\]/, fn ->
          Argus.Config.load(analyses: [:default, Package.Shapes, {Package, wide: 2}])
        end

      assert error.key == [:analyses, Package]
      assert error.message =~ "argus: Argus.Test.Package: unknown keys [:wide]"
      assert error.message =~ "at: :argus → :analyses → Argus.Test.Package"

      assert_raise ArgumentError, ~r/^Argus.Test.Package: unknown keys \[:wide\]/, fn ->
        Argus.run_analyses(@modules, analyses: [{Package, wide: 2}])
      end

      assert_raise ArgumentError, ~r/takes its options as a keyword list/, fn ->
        Argus.Package.analyses({Package, [2]})
      end
    end

    test "a configuration names it once, and its names where a name goes" do
      config =
        Argus.Config.load(
          analyses: [:structure, {Package, wide_from: 2}],
          severity: [wide_shapes: :error]
        )

      assert config.analyses == [:structure, :wide_shapes, :nullary_shapes]

      assert config.packaged == %{
               shape_kinds: %{
                 spec: {Package.Kinds, inputs: %{at_least: [[2]]}, options: [wide_from: 2]},
                 names: [
                   %{name: :wide_shapes, doc: "wide functions", default: true},
                   %{name: :nullary_shapes, doc: "nullary functions", default: true}
                 ]
               }
             }

      assert config.severity == %{wide_shapes: :error}
      assert Argus.Config.analyses([:wide_shapes], :cli, config.packaged) == [:wide_shapes]

      # The module's own name stands for its names, as a set's does for
      # its members, and for the rows its builder could give no name.
      every = Argus.Config.load(analyses: [Package], severity: [shape_kinds: :info])

      assert every.severity ==
               %{wide_shapes: :info, nullary_shapes: :info, shape_kinds: :info}

      # And the list of what is available names them, after argus's own.
      listed = Argus.CLI.list(config)
      assert String.starts_with?(listed, Argus.CLI.list())

      assert String.replace_prefix(listed, Argus.CLI.list(), "") == """

             Analyses of packages this project's configuration names (* = run when none is named):

               * nullary_shapes — nullary functions (Argus.Test.Package.Kinds)
               * wide_shapes — wide functions (Argus.Test.Package.Kinds)
             """
    end

    test "a name it offers and does not run by default is known all the same" do
      package = {Package, wide_from: 2, optional: [:nullary_shapes]}

      config =
        Argus.Config.load(
          analyses: [:structure, package],
          severity: [nullary_shapes: :error],
          ignore: [findings: [{:nullary_shapes, __MODULE__}]]
        )

      # Run when none is named: the default one. Known: both.
      assert config.analyses == [:structure, :wide_shapes]
      assert Analysis.Selection.names(config.packaged) == [:nullary_shapes, :wide_shapes]
      assert config.severity == %{nullary_shapes: :error}
      assert [%{analyses: [:nullary_shapes]}] = config.ignore_findings

      # By name on the command line, and with `--all`.
      named = %Argus.CLI.Options{analyses: [:nullary_shapes]}
      assert Argus.CLI.override(config, named).analyses == [:nullary_shapes]

      every = Argus.CLI.override(config, %Argus.CLI.Options{all: true}).analyses
      assert :nullary_shapes in every and :wide_shapes in every and :ets in every

      # Listed, the one the configuration runs marked.
      assert String.replace_prefix(Argus.CLI.list(config), Argus.CLI.list(), "") == """

             Analyses of packages this project's configuration names (* = run when none is named):

                 nullary_shapes — nullary functions (Argus.Test.Package.Kinds)
               * wide_shapes — wide functions (Argus.Test.Package.Kinds)
             """

      # Named beside its package, it runs on every run.
      always = Argus.Config.load(analyses: [package, :nullary_shapes])
      assert always.analyses == [:wide_shapes, :nullary_shapes]
      assert Argus.CLI.list(always) =~ "  * nullary_shapes"

      # A package may run none of its names unasked.
      asked = {Package, optional: [:wide_shapes, :nullary_shapes]}
      none = Argus.Config.load(analyses: [:structure, asked])
      assert none.analyses == [:structure]
      assert Analysis.Selection.names(none.packaged) == [:nullary_shapes, :wide_shapes]
    end

    test "run_analyses/2 runs the names the package runs by default", %{tmp_dir: dir} do
      assert {:ok, found} =
               Argus.run_analyses(@modules,
                 analyses: [{Package, optional: [:nullary_shapes]}],
                 store: Path.join(dir, "store")
               )

      assert [%{analysis: :wide_shapes}] = found.ran
      assert [_ | _] = found.findings
      assert Enum.all?(found.findings, &(&1.analysis == :wide_shapes))
    end

    test "run_analyses/2 takes the list a configuration takes", %{tmp_dir: dir} do
      store = Path.join(dir, "store")
      ran = fn {:ok, found} -> Enum.map(found.ran, & &1.analysis) end
      run = fn analyses -> Argus.run_analyses(@modules, analyses: analyses, store: store) end
      package = {Package, wide_from: 2, optional: [:nullary_shapes]}

      # A set beside a package, and a name the package offers: what
      # `analyses:` in a `mix.exs` says.
      selection = [:effects, package, :nullary_shapes, :structure]
      config = Argus.Config.load(analyses: selection)
      assert config.analyses == [:effects, :wide_shapes, :nullary_shapes, :structure]
      assert Enum.sort(ran.(run.(selection))) == Enum.sort(config.analyses)

      # A name of the package's is known only beside the package.
      assert run.([:nullary_shapes]) == {:error, {:unknown_analysis, :nullary_shapes}}
      assert run.([:effects, :nope]) == {:error, {:unknown_analysis, :nope}}
      assert run.(:nope) == {:error, {:invalid_analyses, :nope}}

      # A set alone, as before, and in a list.
      assert ran.(run.(:effects)) == [:effects]
      assert ran.(run.([:effects, :effects])) == [:effects]
    end

    test "a placed finding of run_analyses/2 is locate/3's, taken apart and put back", %{
      tmp_dir: dir
    } do
      store = Path.join(dir, "store")
      assert {:ok, found} = Argus.run_analyses(@modules, analyses: [Package], store: store)
      assert [_ | _] = found.findings

      for finding <- found.findings do
        located = Argus.Located.from_finding(finding)
        assert %Argus.Located{file: file, line: line} = located
        assert {file, line} == {finding.file, finding.line}
        refute Map.has_key?(located.finding, :file)
        assert Argus.Located.to_finding(located) == finding
      end

      # What `locate/3` answers for the same findings, before the
      # source refines it, is the same shape.
      unplaced = Enum.map(found.findings, &Argus.Located.from_finding(&1).finding)
      assert {:ok, located} = Argus.locate(@modules, unplaced, store: store)
      assert Enum.map(located, & &1.finding) == unplaced
      assert Enum.map(located, & &1.file) == Enum.map(found.findings, & &1.file)
    end

    test "a module named twice with different rows or options is refused" do
      differing = [Package.Kinds, {Package.Kinds, inputs: %{at_least: [[2]]}}]
      message = ~r/Package.Kinds is named twice, with different rows or options/

      assert_raise ArgumentError, message, fn ->
        Argus.run_analyses(@modules, analyses: differing)
      end

      assert_raise Argus.ConfigError, message, fn -> Argus.Config.load(analyses: differing) end

      assert_raise Argus.ConfigError, message, fn ->
        Argus.Config.load(analyses: [Package, {Package, optional: [:wide_shapes]}])
      end

      # The same module written twice the same way is one program.
      same = [{Package.Kinds, inputs: %{at_least: [[2]]}, options: [wide_from: 2]}]

      assert %{packaged: %{shape_kinds: _} = packaged} =
               Argus.Config.load(analyses: same ++ [{Package, wide_from: 2}, :structure])

      assert map_size(packaged) == 1
    end

    test "two modules may not report under one name" do
      defmodule Echo do
        @behaviour Argus.Analysis
        def name, do: :echo
        def description, do: "a name another module has"
        def analyses(_options), do: [wide_shapes: []]
        def rules, do: Package.Rules
        def extractors, do: []
        def output_relations, do: []
        def finding(_relation, _row), do: {:wide_shapes, %{}}
      end

      assert_raise Argus.ConfigError, ~r/both report under :wide_shapes/, fn ->
        Argus.Config.load(analyses: [Package, Echo])
      end
    end
  end

  describe "an analysis whose program cannot be written" do
    @describetag timeout: 300_000

    test "degrades alone, in a library call as in a project's run", %{tmp_dir: dir} do
      analysis = {__MODULE__.Analysis, inputs: %{at_least: [[3]]}}
      selection = [:failure, __MODULE__.Unwritten, analysis]

      assert {:ok, found} = Argus.run_analyses(@modules, analyses: selection)
      assert [%{analysis: :unwritten, reason: reason, detail: detail}] = found.degraded
      assert Enum.sort(Enum.map(found.ran, & &1.analysis)) == [:failure, :wide]
      assert is_binary(detail)

      root = Projects.synthesize!(:rebar3_app, Path.join(dir, "app"))
      {:ok, project} = Argus.Project.load(:rebar3, root)
      result = Argus.Driver.run(Argus.Config.load(analyses: selection), project: project)

      # The same analysis for the same reason, and the others reported.
      assert %{failure: {:ok, _}, wide: {:ok, _}, unwritten: {:error, ^reason}} = result.located

      # Alone, it is still an answer and no error of the whole call.
      assert {:ok, %Argus.Findings{ran: [], degraded: [%{analysis: :unwritten}]}} =
               Argus.run_analyses(@modules, analyses: [__MODULE__.Unwritten])
    end
  end

  describe "the driver, for a project whose configuration names the analysis" do
    @describetag timeout: 300_000

    defp drive(root, raw) do
      {:ok, project} = Argus.Project.load(:rebar3, root)
      config = Argus.Config.load(raw)
      result = Argus.Driver.run(config, project: project)
      {result, Argus.Report.build(result.located, config, root)}
    end

    defp at(entry, root), do: {Path.relative_to(entry.file, root), entry.line}

    test "its findings are reported beside argus's own, and the next run is warm", %{
      tmp_dir: dir
    } do
      root = Projects.synthesize!(:rebar3_app, Path.join(dir, "app"))
      analysis = {__MODULE__.Analysis, inputs: %{at_least: [[3]]}}

      {result, entries} = drive(root, analyses: [:failure, analysis], severity: [wide: :error])

      assert result.notices == []
      assert %{failure: {:ok, _}, wide: {:ok, _}} = result.located
      assert [_ | _] = Enum.filter(entries, &(&1.analysis == :failure))

      # The project's functions of three arguments, each at its own line.
      wide = Enum.filter(entries, &(&1.analysis == :wide))
      assert Enum.all?(wide, &(&1.severity == :error))

      assert Enum.sort(Enum.map(wide, &at(&1, root))) == [
               {"apps/shop/src/shop_notifier.erl", 20},
               {"apps/shop/src/shop_sonar.erl", 21}
             ]

      # Rendered as any finding is, under its own code.
      text = Argus.Report.Pentiment.format(hd(wide), root, color: false)
      assert text =~ "[argus.wide]"
      assert text =~ "Wide function"

      # What each cost the run, in the run's order: the package's
      # analysis with the time its program took to write inside its own.
      assert [%{analysis: :failure, load_ms: 0}, %{analysis: :wide} = took] = result.timings
      assert took.load_ms <= took.duration_ms
      assert took.finding_count == length(wide)
      assert Argus.Report.Text.timings(result.timings) =~ ~r/^  wide +\d+ +\d+ +2$/m

      {warm, warm_entries} =
        drive(root, analyses: [:failure, analysis], severity: [wide: :error])

      refute warm.changed?
      assert warm_entries == entries

      # Its name is taken where an analysis's is: one module's left out.
      {_result, kept} =
        drive(root, analyses: [analysis], ignore: [findings: [{:wide, :shop_sonar}]])

      assert Enum.map(kept, &at(&1, root)) == [{"apps/shop/src/shop_notifier.erl", 20}]

      # A configuration that names it no more runs argus's own alone.
      {plain, entries} = drive(root, analyses: [:failure])
      assert Map.keys(plain.located) == [:failure]
      assert Enum.all?(entries, &(&1.analysis == :failure))
    end
  end

  describe "an analysis whose builder raises on a row" do
    @describetag timeout: 300_000

    import ExUnit.CaptureIO

    test "is said by a project's run as by a library call", %{tmp_dir: dir} do
      selection = [:failure, __MODULE__.Raises]
      store = Path.join(dir, "store")

      assert {:ok, found} = Argus.run_analyses(@modules, analyses: selection, store: store)
      assert [%{analysis: :raises, reason: reason}] = found.degraded
      assert {:finding_builder_crashed, %RuntimeError{}} = reason
      assert Enum.sort(Enum.map(found.ran, & &1.analysis)) == [:failure, :raises]

      root = Projects.synthesize!(:rebar3_app, Path.join(dir, "app"))
      {:ok, project} = Argus.Project.load(:rebar3, root)
      config = Argus.Config.load(analyses: selection, store: store)
      result = Argus.Driver.run(config, project: project)

      # It reported, the rows it raised on among its findings, and the
      # run says which analysis and why.
      assert %{failure: {:ok, _}, raises: {:ok, [_ | _]}} = result.located
      assert %{raises: [%{relation: :shape, exception: %RuntimeError{}} | _]} = result.failures
      refute is_map_key(result.failures, :failure)

      assert [%{analysis: :raises, reason: ^reason}] =
               Argus.Driver.Result.builder_failures(result)

      notices = Argus.Report.Notice.from_result(result, config, root)
      assert [notice] = Enum.filter(notices, &(&1.kind == :builder_crashed))
      assert notice.severity == :error
      assert notice.message =~ "raises"

      # And the command does not exit as a run that went well does.
      options = %Argus.CLI.Options{format: :json}

      {status, _printed} =
        with_io(:stderr, fn ->
          {status, _json} =
            with_io(fn ->
              Argus.CLI.report(result, notices, config, options, root, root).status
            end)

          status
        end)

      assert status == 3
    end
  end

  test "what is not handed is missing by name, never empty" do
    assert {:error, %Argus.MissingRelationError{relation: "width_of", reason: :unwritten}} =
             Argus.analyze(@modules, @rules, inputs: %{at_least: [[2]], skipped: []})

    assert {:error, %Argus.MissingRelationError{relation: missing, reason: :unwritten}} =
             Argus.analyze(@modules, @rules, extractors: @extractors, inputs: %{skipped: []})

    assert missing == "at_least"
  end

  test "the store keeps the extractor's rows between calls", %{tmp_dir: dir} do
    counter = :counters.new(1, [])
    :persistent_term.put({__MODULE__, :extracted}, counter)
    on_exit(fn -> :persistent_term.erase({__MODULE__, :extracted}) end)
    store = Path.join(dir, "store")

    assert {:ok, first} = analyze(%{at_least: [[2]], skipped: []}, store: store)
    assert :counters.get(counter, 1) == length(@modules)

    # The same modules again, under other options: solved again, and
    # extracted by no one.
    assert {:ok, _other} = analyze(%{at_least: [[3]], skipped: []}, store: store)
    assert analyze(%{at_least: [[2]], skipped: []}, store: store) == {:ok, first}
    assert :counters.get(counter, 1) == length(@modules)
  end

  test "a facts directory holds the extractor's relations, and is solved with the options" do
    assert {:ok, facts} = Argus.FactsDir.extract(@modules, [@rules], extractors: @extractors)
    on_exit(fn -> Argus.Test.Files.rm_rf!(Path.dirname(facts)) end)

    assert File.read!(Path.join(facts, "width_of.facts")) != ""

    assert {:ok, rows} =
             Argus.FactsDir.run_rules(facts, @rules, inputs: %{at_least: [[2]], skipped: []})

    assert sorted(rows) == %{"wide_function" => wide(2, [])}
  end

  test "the extractor's declarations are the rule module's" do
    assert Declarations.from_rules(__MODULE__.Facts, [:width_of]) == %{
             types: [
               %{
                 name: :width,
                 constructors: [
                   %{name: :narrow, fields: []},
                   %{name: :wide, fields: [arity: :number]}
                 ]
               }
             ],
             relations: [
               %{
                 name: :width_of,
                 fields: [func: :func_id, width: {:value, :width}, spelled: :symbol]
               }
             ]
           }

    # Through the program that includes them, too.
    assert Declarations.from_rules(__MODULE__.Wide, [:width_of]) ==
             Declarations.from_rules(__MODULE__.Facts, [:width_of])

    assert_raise ArgumentError, ~r/declares no input relation `wide_function`/, fn ->
      Declarations.from_rules(__MODULE__.Wide, [:wide_function])
    end
  end

  test "an option that cannot mean what it says is refused, saying why" do
    assert_raise ArgumentError, ~r/`function_def` is a relation of argus's facts/, fn ->
      analyze(%{function_def: []})
    end

    assert_raise ArgumentError, ~r/`call_edge` is a relation of a stage/, fn ->
      analyze(%{call_edge: []})
    end

    assert_raise ArgumentError, ~r/`width_of` is a relation of an extractor/, fn ->
      analyze(%{width_of: []})
    end

    assert_raise ArgumentError,
                 ~r/"two" is given in column 1, `arity`, of the input `at_least`.*is no `number`/,
                 fn ->
                   analyze(%{at_least: [["two"]], skipped: []})
                 end

    assert_raise ArgumentError, ~r/Argus.Extractors.ETS is one of argus's own/, fn ->
      Argus.analyze(@modules, @rules, extractors: [Argus.Extractors.ETS])
    end

    assert_raise ArgumentError, ~r/String is no extractor the query graph can run/, fn ->
      Argus.analyze(@modules, @rules, extractors: [String])
    end

    assert_raise ArgumentError, ~r/gives rows to the inputs of a rule module's own/, fn ->
      Argus.analyze(@modules, :ets, inputs: %{at_least: [[2]]})
    end
  end
end
