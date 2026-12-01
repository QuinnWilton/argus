defmodule Argus.Analysis.PointsToBudgetTest do
  @moduledoc """
  Which points-to stage runs is a function of the facts
  (`Argus.Analysis.Extraction.derive_points_to/2`): the full stage
  within its row budget (`Argus.Rules.Clientlib.PointsToStage`'s limits, which the
  engine enforces by refusing the solve), the selective one past it, the
  field-insensitive one past even that, and a failure, never a switch of stage,
  when the engine runs out of time.

  The programs are TermFlow's summaries written by hand: a merge
  function `merge/1` whose parameter every caller hands a term holding
  the one registered process, and which hands that parameter on to
  `helpers` helpers. Each helper's parameter then points to every
  caller's term, `callers × helpers` rows of `var_points_to` built from
  `callers + helpers` rows of facts: the shape of the merged heap that
  outgrew the full stage on Ash. A call in `merge/1` on the term's
  field reaches the process from every caller.
  """
  # Not async: two tests solve copies of the stage programs as argus's own
  # (`:dl_root`, application-wide) or under a failing engine
  # (`Argus.Test.FailingEngine`, a VM-wide variable).
  use ExUnit.Case, async: false
  @moduletag :flowlog
  # The copies' engines are built once per version of the rules.
  @moduletag timeout: 1_800_000

  import ExUnit.CaptureLog

  alias Argus.Analysis
  alias Argus.Test.Facts
  alias Argus.Test.Files
  alias Argus.Test.Fixtures.HubBehaviour
  alias Argus.Test.Fixtures.PidFlow

  @moduletag :tmp_dir

  # The budget a copy of the rules holds the stages to, and heaps within
  # and past it: the same rules over a few hundred rows instead of a
  # hundred thousand, so the tests solve in milliseconds.
  @budget 1_000
  @within {20, 15}
  @over {40, 30}
  # Past the shipped budget (100,000 rows): 800 × 700 = 560,000 parameter
  # rows, for a full fixpoint slow enough to outlive a short timeout.
  @slow {800, 700}

  @proc "spawn M:start/0#1"

  # A facts directory holding every relation the stage reads, empty but
  # for the merged heap's summaries.
  defp merged_heap!(dir, {callers, helpers}) do
    File.mkdir_p!(dir)
    {:ok, inputs} = Argus.FlowLog.input_files(Analysis.points_to_rules_path())
    for file <- inputs, do: File.write!(Path.join(dir, file), "")

    merge = "M:merge/1"
    # A term is named as extraction names one: by the instruction that
    # builds it.
    term = fn i -> "M:c#{i}/0#0" end

    # The term-flow rows hold a source, written as extraction writes it:
    # the value's id in the column, its row in the constructor's given
    # relation beside it.
    Facts.write!(dir, %{
      process_start: [["s0", "M:start/0", @proc, "spawn", "M:loop/0"]],
      process_register_var: [["r0", "M:start/0", "reg", {:process, @proc}]],
      term_allocation: for(i <- 1..callers, do: ["M:c#{i}/0", term.(i), "tuple", "", "1"]),
      field_store: for(i <- 1..callers, do: ["M:c#{i}/0", term.(i), "{0}", {:name, "reg"}]),
      call_arg_var:
        for(i <- 1..callers, do: ["a#{i}", "M:c#{i}/0", merge, "0", "call", {:term, term.(i)}]) ++
          for(j <- 1..helpers, do: ["b#{j}", merge, "M:h#{j}/1", "0", "call", {:param, "0"}]),
      field_load: [[merge, "l0", "{0}", {:param, "0"}]],
      process_call_var: [["k0", merge, "call", {:load, "l0"}]]
    })

    dir
  end

  # The stage's programs. Each one's file holds its program whole, so
  # what all three are held to (the budget, the hub threshold, the full
  # stage's rules) stands in each of the three.
  @stage_programs ~w(points_to.dl points_to_selective.dl points_to_field_insensitive.dl)

  # A copy of argus's rules under `dir`, its stage programs edited by
  # `edit` (`%{relative_path => fun(text) -> text}`): what an engine
  # built for them answers.
  defp rules_copy!(dir, edits) do
    root = Path.join(dir, "dl")
    File.cp_r!(Argus.RuleTree.root(), root)

    for {file, edit} <- edits do
      path = Path.join(root, file)
      text = File.read!(path)
      edited = edit.(text)
      # An edit replaces text: one that finds none to replace edits nothing.
      assert edited != text, "the edit of #{file} changed nothing"
      File.write!(path, edited)
    end

    root
  end

  # One edit of what every program of the stage holds, for each of them.
  defp every_stage_program(edit), do: Map.new(@stage_programs, &{&1, edit})

  # Both stages held to `@budget` rows, as the paths a derivation takes.
  defp budgeted!(tmp) do
    dir = Path.join(tmp, "budgeted")
    File.mkdir_p!(dir)

    # An object is a hub past a thousand holders, as many as these heaps
    # hold in all: the copy scales that down with the budget.
    rules =
      rules_copy!(
        dir,
        every_stage_program(fn text ->
          text
          |> String.replace("100000)", "#{@budget})")
          |> String.replace("n > 1000,", "n > 20,")
        end)
      )

    paths(rules)
  end

  defp paths(rules) do
    [
      rules_path: Path.join(rules, "points_to.dl"),
      selective_rules_path: Path.join(rules, "points_to_selective.dl"),
      field_insensitive_rules_path: Path.join(rules, "points_to_field_insensitive.dl")
    ]
  end

  # Every stage held to a budget every program here outgrows but the
  # field-insensitive one, whose var_points_to and field_points_to hold
  # no object.
  # The budget with the parenthesis that closes it: the limit on the
  # stage's objects is a larger number that begins with its digits, and
  # stays as it is.
  defp tiny_budget(text), do: String.replace(text, "100000)", "10)")

  # The full stage held to a limit of no rows, which any row it finds
  # outgrows: an edit of the full program's file alone, so the selective
  # one keeps its own budget and runs as it would.
  defp full_overflows(text),
    do:
      String.replace(text, ".limitsize var_points_to(n=100000)", ".limitsize var_points_to(n=0)")

  # The field-insensitive pass held to a budget, where the shipped rules
  # give it none: what a program outgrows when it outgrows that stage.
  defp field_insensitive_budget(text),
    do: text <> "\n.limitsize field_insensitive_points_to(n=10)\n"

  # An object is a hub once two variables hold it, where the shipped
  # rules ask for a thousand: a fixture of a few functions has one.
  defp few_holders(text), do: String.replace(text, "n > 1000,", "n > 1,")

  defp staged(dir) do
    Map.new(Analysis.points_to_relations(), fn relation ->
      {relation, File.read!(Path.join(dir, relation <> ".facts"))}
    end)
  end

  defp staged_nothing?(dir),
    do:
      not Enum.any?(Analysis.points_to_relations(), &File.exists?(Path.join(dir, &1 <> ".facts")))

  # Sorted: a relation is a set, and the backends write its rows in
  # orders of their own.
  defp rows(dir, relation) do
    read = &(dir |> Path.join(&1 <> ".facts") |> File.read!() |> Argus.Tsv.decode())

    # A function's column and an object's hold the value's id in a fact
    # file: read back here as host code holds each (the function's ID,
    # the object's name), from the given rows.
    declared = Argus.Values.declared()

    given =
      for %{name: name} <- Argus.Values.given(declared.types),
          File.exists?(Path.join(dir, "#{name}.facts")),
          into: %{},
          do: {name, read.(Atom.to_string(name))}

    tables = Argus.Values.tables(given, declared)

    {:ok, columns} =
      with :error <- Argus.Schema.columns(String.to_atom(relation)),
           do: Argus.Staged.columns(relation)

    rows =
      for row <- read.(relation) do
        for {cell, {_name, kind}} <- Enum.zip(row, columns) do
          case Argus.Values.type_of(kind) do
            nil -> cell
            type -> Argus.Values.value(cell, type, tables)
          end
        end
      end

    Enum.sort(rows)
  end

  test "a program within the budget runs the full stage", %{tmp_dir: tmp} do
    dir = merged_heap!(Path.join(tmp, "within"), @within)

    assert :ok = Analysis.derive_points_to(dir, budgeted!(tmp))
    assert rows(dir, "points_to_mode") == [["full"]]
    {callers, _} = @within
    assert length(rows(dir, "process_call")) == callers
  end

  test "a program whose fixpoint outgrows the budget runs selective, its hub field-insensitively",
       %{tmp_dir: tmp} do
    dir = merged_heap!(Path.join(tmp, "over"), @over)
    budgeted = budgeted!(tmp)

    log = capture_log(fn -> assert :ok = Analysis.derive_points_to(dir, budgeted) end)

    assert log =~ "outgrew its budget (var_points_to reached"
    assert log =~ "resolving 1 hub objects field-insensitively (#{@proc})"
    assert rows(dir, "points_to_mode") == [["selective"]]
    # What it reported is read back, not left among the facts.
    refute File.exists?(Path.join(dir, "hub_object.csv"))

    # The same targets the full stage would find: every caller's term
    # holds the process, and merge/1 calls it for each.
    {callers, _} = @over
    targets = rows(dir, "process_call")
    assert length(targets) == callers
    assert Enum.all?(targets, &(List.last(&1) == @proc))
    assert rows(dir, "call_site_target") == [["k0", "M:merge/1", "call", @proc]]
  end

  @tag :capture_log
  test "which stage runs is a function of the facts, not of the engine's speed",
       %{tmp_dir: tmp} do
    budgeted = budgeted!(tmp)

    for {name, size} <- [within: @within, over: @over] do
      fast = merged_heap!(Path.join(tmp, "#{name}-fast"), size)
      slowed = merged_heap!(Path.join(tmp, "#{name}-slow"), size)

      assert :ok = Analysis.derive_points_to(fast, [workers: 4] ++ budgeted)
      assert :ok = Analysis.derive_points_to(slowed, [workers: 1] ++ budgeted)
      assert staged(slowed) == staged(fast), "#{name}: a slower engine staged other rows"
    end
  end

  # A failed stage stages nothing, and leaves a directory as it found
  # it: rows an earlier derivation staged over the same facts are the
  # answer, and another derivation into the directory may be reading
  # them. `fail` derives into a directory and returns the log.
  defp fails_as_found!(tmp, name, size \\ @within, fail) do
    fresh = merged_heap!(Path.join(tmp, name), size)
    staged_dir = merged_heap!(Path.join(tmp, name <> "-staged"), size)
    assert :ok = Analysis.derive_points_to(staged_dir)
    before = staged(staged_dir)

    log = capture_log(fn -> Enum.each([fresh, staged_dir], fail) end)

    assert staged_nothing?(fresh)
    assert staged(staged_dir) == before
    # Nothing else is left behind: no report, no solve's own directory.
    assert Enum.sort(File.ls!(staged_dir)) ==
             Enum.sort(File.ls!(fresh) ++ Enum.map(Map.keys(before), &"#{&1}.facts"))

    log
  end

  test "a stage that runs out of time fails and stages nothing", %{tmp_dir: tmp} do
    # Over the budget, the full fixpoint alone takes far longer than this.
    log =
      fails_as_found!(tmp, "late", @slow, fn dir ->
        assert {:error, {:points_to, :flowlog_timeout}} =
                 Analysis.derive_points_to(dir, timeout: 50)
      end)

    assert log =~ "did not finish within the solve's timeout"
  end

  test "a program that outgrows the budget even selective runs field-insensitive",
       %{tmp_dir: tmp} do
    dir = merged_heap!(Path.join(tmp, "over-selective"), @within)
    copies = paths(rules_copy!(tmp, every_stage_program(&tiny_budget/1)))

    log = capture_log(fn -> assert :ok = Analysis.derive_points_to(dir, copies) end)

    assert log =~ "and so did the selective one (var_points_to reached"
    assert log =~ "ran it field-insensitive, resolving every object that way (1)"
    assert rows(dir, "points_to_mode") == [["field_insensitive"]]
    assert rows(dir, "approximated_process") == [[@proc]]

    # The field-insensitive pass finds the targets the full stage would.
    {callers, _} = @within
    assert length(rows(dir, "process_call")) == callers
    assert rows(dir, "call_site_target") == [["k0", "M:merge/1", "call", @proc]]
  end

  test "a stage that outgrows the budget even field-insensitive fails and stages nothing",
       %{tmp_dir: tmp} do
    copies =
      paths(
        rules_copy!(
          tmp,
          Map.put(
            every_stage_program(&tiny_budget/1),
            "points_to_field_insensitive.dl",
            &(&1 |> tiny_budget() |> field_insensitive_budget())
          )
        )
      )

    log =
      fails_as_found!(tmp, "over-field-insensitive", fn dir ->
        assert {:error, {:points_to, {:over_budget, [{"field_insensitive_points_to", rows, 10}]}}} =
                 Analysis.derive_points_to(dir, copies)

        assert rows > 10
      end)

    assert log =~ "outgrew its budget even field-insensitive"
  end

  describe "through a store" do
    @describetag :cache

    test "a selective run names the hub objects it resolved, as the facts name them",
         %{tmp_dir: tmp} do
      # A store that every handler of a behaviour is handed: with the
      # full stage held to no rows and a hub asked for two holders, the
      # selective stage resolves the store field-insensitively.
      Application.put_env(
        :argus_beam,
        :dl_root,
        rules_copy!(
          tmp,
          Map.put(
            every_stage_program(&few_holders/1),
            "points_to.dl",
            &(&1 |> full_overflows() |> few_holders())
          )
        )
      )

      try do
        log =
          capture_log(fn ->
            {:ok, dir} =
              Analysis.extract_facts(HubBehaviour.modules(), [:startup],
                store: Path.join(tmp, "store")
              )

            try do
              send(
                self(),
                {rows(dir, "points_to_mode"), rows(dir, "approximated_process"),
                 rows(dir, "process_start")}
              )
            after
              Files.rm_rf!(Path.dirname(dir))
            end
          end)

        assert_received {[["selective"]], hubs, starts}

        # The store, by the name its start has in the facts, and the
        # instance `Dispatch.run/1` keeps of it, which only a rule builds
        # and names. The solve wrote each as an id: the stage's warning
        # (and the report's notice, which is handed the same list) shows
        # the names, read back through the program's plan.
        assert [store] = for([_id, _func, process, "server" | _] <- starts, do: process)
        assert store =~ ~r/^server .*HubBehaviour\.Store:start_link\/1#\d+$/
        assert [[^store], [kept]] = hubs
        assert kept =~ ~r/^start .*HubBehaviour\.Dispatch:run\/1#\d+$/

        assert log =~
                 "ran it selective, resolving 2 hub objects field-insensitively (#{store}, #{kept})"
      after
        Application.delete_env(:argus_beam, :dl_root)
      end
    end

    test "the stage's mode is kept with its outputs, and a warm run solves no selective stage",
         %{tmp_dir: tmp} do
      store = Path.join(tmp, "store")

      modules =
        for name <- ~w(SafeCall UserA UserB TargetA TargetB), do: Module.concat(PidFlow, name)

      extract = fn ->
        {:ok, dir} = Analysis.extract_facts(modules, [:startup], store: store)

        try do
          {rows(dir, "points_to_mode"), rows(dir, "process_call")}
        after
          Files.rm_rf!(Path.dirname(dir))
        end
      end

      {:ok, full_dir} = Analysis.extract_facts(modules, [:startup])
      full = rows(full_dir, "process_call")
      Files.rm_rf!(Path.dirname(full_dir))

      # The full solve outgrows a budget of no rows: the selective one
      # runs, and over these modules finds no hub object.
      Application.put_env(
        :argus_beam,
        :dl_root,
        rules_copy!(tmp, %{"points_to.dl" => &full_overflows/1})
      )

      try do
        cold = capture_log(fn -> send(self(), extract.()) end)
        assert_received {[["selective"]], ^full}
        assert cold =~ "ran it selective"

        # The selective stage's engine cannot run now: a warm run reads
        # its outputs back. The full program is refused again each run:
        # a solve a limit stops keeps nothing (`Argus.FlowLog.Solve`), so
        # its engine runs until the limit refuses it.
        Argus.Test.FailingEngine.with(["points_to_selective.dl"], fn ->
          warm = capture_log(fn -> send(self(), extract.()) end)
          assert_received {[["selective"]], ^full}
          assert warm =~ "ran it selective"
        end)
      after
        Application.delete_env(:argus_beam, :dl_root)
      end
    end
  end
end
