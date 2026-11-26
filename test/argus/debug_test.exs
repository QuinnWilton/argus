defmodule Argus.DebugTest.Selected do
  @moduledoc "The functions named `init`."
  use Herbrand.Rules

  include Argus.Rules.Base
  relation selected(func: func_id)
  rule selected(f), do: function_def(func: f, name: "init")
  output selected
end

defmodule Argus.DebugTest.Probed do
  @moduledoc "An output derived from a relation the program does not output."
  use Herbrand.Rules

  include Argus.Rules.Base
  relation intermediate(func: func_id)
  rule intermediate(f), do: function_def(func: f, name: "init")
  relation result(func: func_id)
  rule result(f), do: intermediate(f)
  output result
end

defmodule Argus.DebugTest do
  use ExUnit.Case, async: true
  @moduletag :flowlog
  @moduletag :tmp_dir

  alias Argus.Debug
  alias Argus.Debug.Program
  alias Argus.Test.{Files, Memo}

  defmodule EmptyExtractor do
    @behaviour Argus.Extractor
    @impl true
    def relations, do: [:tutorial_site]
    @impl true
    def extract(_data), do: %{}
  end

  # A bundle of a program of the test's own: a rule module, or the text
  # of a program whose files are the test's subject.
  defp custom_bundle(tmp, program \\ __MODULE__.Selected, opts \\ []) do
    rules = Path.join(tmp, "custom.dl")

    if is_atom(program),
      do: Argus.Test.Rules.write!(program, rules),
      else: File.write!(rules, program)

    Debug.capture!(
      [Argus.Test.Fixtures.CleansUpEnteringLoop],
      {:custom, rules},
      Path.join(tmp, "bundle"),
      opts
    )
  end

  # One bundle for the tests that only read it; a test that edits, moves
  # or solves a bundle again captures its own.
  setup_all do
    %{shared: custom_bundle(Files.tmp_dir!("argus_debug"))}
  end

  test "a relation a rule module keeps private is named as the rules name it" do
    declared = ~w[call_edge a_rules__helper b_rules__helper a_rules__own walk__reaches]

    # A name the program declares is itself, and so is one nothing ends with.
    assert Program.named!(declared, "call_edge") == "call_edge"
    assert Program.named!(declared, "walk__reaches") == "walk__reaches"
    assert Program.named!(declared, "missing") == "missing"

    # One module's own.
    assert Program.named!(declared, "own") == "a_rules__own"

    # Two modules each keep one: the name says which.
    error = assert_raise ArgumentError, fn -> Program.named!(declared, "helper") end
    assert error.message =~ "`a_rules__helper`, `b_rules__helper`"
    assert Program.named!(declared, "b_rules__helper") == "b_rules__helper"
  end

  test "PR #8 inspection preserves graph outputs and exposes process-local intermediates", %{
    tmp_dir: tmp
  } do
    modules = [
      Argus.Test.Fixtures.CleansUpEnteringLoop,
      Argus.Test.Fixtures.LeaksEnteringLoop,
      Argus.Test.Fixtures.LeaksBesideAnotherLoop,
      Argus.Test.Fixtures.OtherLoop
    ]

    root =
      Debug.capture!(modules, :shutdown, Path.join(tmp, "bundle"),
        probes: ["traps_elsewhere", "enters_own_loop", "enters_loop_of__reaches"]
      )

    assert {:ok, expected} = Memo.analyze(modules, :shutdown)

    for {name, rows} <- expected do
      assert Debug.rows!(root, name, limit: 10_000).rows |> Enum.sort() == Enum.sort(rows)
    end

    never_runs = Debug.rows!(root, "cleanup_defect", where: [{"kind", "never_runs"}])

    assert Enum.map(never_runs.rows, &hd/1) |> Enum.sort() == [
             "Argus.Test.Fixtures.LeaksBesideAnotherLoop",
             "Argus.Test.Fixtures.LeaksEnteringLoop"
           ]

    own = Debug.rows!(root, "enters_own_loop")
    assert Enum.any?(own.rows, &(&1 == ["Argus.Test.Fixtures.CleansUpEnteringLoop:init/1"]))

    refute Enum.any?(
             own.rows,
             &(&1 == ["Argus.Test.Fixtures.LeaksBesideAnotherLoop:run_other/1"])
           )

    assert Debug.rows!(root, "traps_elsewhere").rows == [
             ["Argus.Test.Fixtures.LeaksBesideAnotherLoop:run_other/1"]
           ]

    assert [
             "Argus.Test.Fixtures.LeaksBesideAnotherLoop:run_other/1",
             "Argus.Test.Fixtures.OtherLoop"
           ] in Debug.rows!(root, "enters_loop_of__reaches").rows

    description = Debug.describe!(root, "enters_loop_of__reaches")
    assert Enum.map(description.fields, & &1["name"]) == ["func", "target"]

    assert Enum.any?(
             description.sources,
             &String.contains?(&1.text, ".decl enters_loop_of__reaches")
           )

    assert Enum.any?(
             Debug.describe!(root, "ignored_error_result").producers,
             &(&1["module"] == "Argus.Extractors.ErrorHandling")
           )

    location = Debug.locate!(root, "Argus.Test.Fixtures.CleansUpEnteringLoop:init/1")
    assert String.ends_with?(location.file, "test/fixtures/error_handling_fixture.ex")
    assert is_integer(location.line) and location.line > 0

    assert "instruction" in Debug.relations!(root)
    assert File.read!(Path.join(root, "facts/extraction_error.facts")) == ""
  end

  test "a moved bundle reruns copied custom includes after the original is deleted", %{
    tmp_dir: tmp
  } do
    # The subject is the program's files, so it is text: a program that
    # includes a file of its own, declaring the input as the base does.
    File.write!(Path.join(tmp, "inputs.dl"), """
    .type func_id <: symbol
    .decl function_def(func: func_id, mod: symbol, name: symbol, arity: number, exported: number) mutable
    .input function_def
    """)

    root =
      custom_bundle(tmp, """
      .include "inputs.dl"
      .decl selected(func: symbol)
      selected(f) :- function_def(f, _, "init", _, _).
      .output selected
      """)

    File.rm!(Path.join(tmp, "custom.dl"))
    File.rm!(Path.join(tmp, "inputs.dl"))
    moved = Path.join(tmp, "moved")
    File.rename!(root, moved)
    before = Debug.rows!(moved, "selected").rows
    run = Debug.solve!(moved)
    assert String.starts_with?(run, moved)
    assert before != []
    assert Debug.rows!(moved, "selected").rows == before
  end

  test "failed compilation leaves the previous successful run readable", %{tmp_dir: tmp} do
    root = custom_bundle(tmp)
    latest = File.read!(Path.join(root, "latest.json"))
    before = Debug.rows!(root, "selected").rows
    path = Path.join(root, Debug.manifest!(root)["program"])
    File.write!(path, "this is not datalog\n", [:append])

    assert_raise ArgumentError, ~r/could not compile/, fn -> Debug.solve!(root) end
    assert File.read!(Path.join(root, "latest.json")) == latest
    assert Debug.rows!(root, "selected").rows == before
  end

  test "a custom extractor's empty declared relation is written, not inferred from absence", %{
    tmp_dir: tmp
  } do
    root =
      custom_bundle(
        tmp,
        """
        .decl tutorial_site(func: symbol) mutable
        .input tutorial_site
        .output tutorial_site
        """,
        extractors: [EmptyExtractor]
      )

    assert File.read!(Path.join(root, "facts/tutorial_site.facts")) == ""
    assert Debug.rows!(root, "tutorial_site").rows == []

    assert Enum.any?(
             Debug.describe!(root, "tutorial_site").producers,
             &(&1["module"] == "Argus.DebugTest.EmptyExtractor")
           )

    File.rm!(Debug.rows!(root, "tutorial_site", from: :facts).path)

    assert_raise ArgumentError, ~r/missing relation file/, fn ->
      Debug.rows!(root, "tutorial_site", from: :facts)
    end
  end

  test "failed restaging preserves extracted facts and the previous staged snapshot", %{
    tmp_dir: tmp
  } do
    root = custom_bundle(tmp)
    latest = File.read!(Path.join(root, "latest.json"))
    extracted = File.read!(Path.join(root, "facts/function_def.facts"))
    previous = Debug.rows!(root, "call_edge", from: :facts)
    staged = File.read!(previous.path)
    File.write!(Path.join(root, "rules/stage0.dl"), "not a program\n")

    assert_raise ArgumentError, ~r/derive stage 0/, fn ->
      Debug.solve!(root, restage: true)
    end

    assert File.read!(Path.join(root, "latest.json")) == latest
    assert File.read!(Path.join(root, "facts/function_def.facts")) == extracted
    refute File.exists?(Path.join(root, "facts/call_edge.facts"))
    assert File.read!(previous.path) == staged
    assert Debug.rows!(root, "call_edge", from: :facts).rows == previous.rows
  end

  test "an edited output declaration exposes its new column names", %{tmp_dir: tmp} do
    root = custom_bundle(tmp)
    previous = Debug.snapshot!(root)["directory"]
    original = Debug.rows!(root, "selected")
    path = Path.join(root, Debug.manifest!(root)["program"])
    File.write!(path, String.replace(File.read!(path), "selected(func:", "selected(caller:"))
    Debug.solve!(root)

    assert Debug.rows!(root, "selected", where: [{"caller", "not-present"}]).fields == ["caller"]
    assert Debug.rows!(root, "selected").rows != []
    assert Debug.rows!(root, "selected", run: previous).fields == ["func"]
    assert Debug.rows!(root, "selected", run: previous).rows == original.rows
    assert File.regular?(Path.join([root, previous, "run.json"]))

    assert Enum.all?(Debug.describe!(root, "selected", run: previous).sources, fn source ->
             String.starts_with?(source.path, previous <> "/rules/")
           end)
  end

  test "bounded rows use named columns, reject unknown filters and distinguish truncation", %{
    shared: root
  } do
    table = Debug.rows!(root, "function_def", limit: 1)
    assert length(table.rows) == 1
    assert table.more?

    filtered = Debug.rows!(root, "function_def", where: [{"name", "init"}])
    assert Enum.all?(filtered.rows, &(Enum.at(&1, 2) == "init"))
    refute filtered.more?

    assert_raise ArgumentError, ~r/unknown column typo/, fn ->
      Debug.rows!(root, "function_def", where: [{"typo", "init"}])
    end

    assert_raise ArgumentError, ~r/limit must be positive/, fn ->
      Debug.rows!(root, "function_def", limit: 0)
    end

    assert_raise ArgumentError, ~r/offset must be non-negative/, fn ->
      Debug.rows!(root, "function_def", offset: -1)
    end
  end

  test "capture refuses an existing destination without changing its contents", %{shared: root} do
    before = File.read!(Path.join(root, "bundle.json"))

    assert_raise ArgumentError, ~r/already exists/, fn ->
      Debug.capture!([Argus.Test.Fixtures.CleansUpEnteringLoop], :shutdown, root)
    end

    assert File.read!(Path.join(root, "bundle.json")) == before
  end

  test "a relation the program does not output can be probed without editing it", %{
    tmp_dir: tmp
  } do
    root =
      custom_bundle(tmp, __MODULE__.Probed, probes: ["intermediate"])

    assert [_ | _] = rows = Debug.rows!(root, "intermediate").rows
    assert Debug.rows!(root, "result").rows == rows
  end

  test "CLI row output keeps headers and gives an actionable filter error", %{shared: root} do
    output =
      ExUnit.CaptureIO.capture_io(fn ->
        Mix.Tasks.Argus.Debug.run(["rows", root, "function_def", "--where", "name=init"])
      end)

    assert output =~ "func\tmod\tname\tarity\texported"
    assert output =~ "CleansUpEnteringLoop:init/1"

    assert_raise Mix.Error, ~r/column=value/, fn ->
      Mix.Tasks.Argus.Debug.run(["rows", root, "function_def", "--where", "bad"])
    end
  end
end
