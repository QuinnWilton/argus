defmodule Argus.Findings.InlinedTest do
  @moduledoc """
  A call written once in a helper that is read at its callers is one
  finding, however many callers there are (`Argus.Findings.Inlined`).

  The property writes modules whose one reported call stands in a
  private helper that only forwards to it, called from a drawn number
  of functions, each in a shape of its own. Nothing says what is
  reported of a call: each module is compared with the same module of
  one caller, and must be reported as that one is, with each further
  caller a frame of the finding.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Findings.Inlined
  alias Argus.InstrId
  alias Argus.Test.{Files, Metamorphic, Runs}

  @moduletag :flowlog

  # Calls `unsafe_input` reports of any caller's argument, each as a
  # kind of its own.
  @calls [
    ":erlang.binary_to_term(arg)",
    "Code.eval_string(arg)",
    "String.to_atom(arg)",
    ":os.cmd(arg)",
    ":zlib.gunzip(arg)"
  ]

  defp a_case do
    gen all(
          call <- member_of(@calls),
          callers <- list_of(member_of([:tail, :wrapped, :bound]), min_length: 1, max_length: 4)
        ) do
      %{call: call, callers: callers}
    end
  end

  defp source(name, %{call: call, callers: callers}) do
    functions =
      for {shape, index} <- Enum.with_index(callers) do
        case shape do
          :tail -> "def caller_#{index}(arg), do: go(arg)"
          :wrapped -> "def caller_#{index}(arg), do: {:answer, go(arg)}"
          :bound -> "def caller_#{index}(arg) do\nanswer = go(arg)\n[answer, #{index}]\nend"
        end
      end

    """
    defmodule #{name} do
      #{Enum.join(functions, "\n")}
      defp go(arg), do: #{call}
    end
    """
  end

  # What a module is reported as: each finding's kind, severity and
  # function, and the functions of the frames that say the same call is
  # read at another caller.
  defp reported(findings, module) do
    for %{mfa: {^module, function, _arity}} = finding <- findings do
      also =
        for %{label: label, mfa: {_module, function, _arity}} <- finding.related,
            label == Inlined.label(),
            do: function

      {finding.kind, finding.severity, function, Enum.sort(also)}
    end
    |> Enum.sort()
  end

  property "a call in a helper with several callers is reported as with one, the others as frames" do
    check all(
            cases <- list_of(a_case(), min_length: 1, max_length: 4),
            max_runs: Runs.property_runs()
          ) do
      root = "Argus.InlinedTest.R#{System.unique_integer([:positive])}"

      named =
        for {one, index} <- Enum.with_index(cases) do
          {one, "#{root}.Several#{index}", "#{root}.Single#{index}"}
        end

      text =
        Enum.map_join(named, "\n", fn {one, several, single} ->
          source(several, one) <> source(single, %{one | callers: Enum.take(one.callers, 1)})
        end)

      dir = Files.tmp_dir!("argus_inlined")
      {modules, _warnings} = Code.with_diagnostics(fn -> Code.compile_string(text) end)

      beams =
        for {module, beam} <- modules do
          :code.purge(module)
          :code.delete(module)
          path = Path.join(dir, "#{module}.beam")
          File.write!(path, beam)
          path
        end

      findings = Metamorphic.findings(beams, analyses: [:unsafe_input])

      for {one, several, single} <- named do
        alone = reported(findings, Module.concat([single]))
        assert alone != [], "nothing is reported of #{one.call}"

        others = for index <- 1..(length(one.callers) - 1)//1, do: :"caller_#{index}"

        assert reported(findings, Module.concat([several])) ==
                 for(
                   {kind, severity, function, []} <- alone,
                   do: {kind, severity, function, others}
                 )
      end
    end
  end

  describe "once/2" do
    defp finding(function, index, kind \\ "kind") do
      %{
        analysis: :unsafe_input,
        kind: kind,
        severity: :warning,
        title: "a title",
        module: Demo,
        mfa: {Demo, function, 1},
        instr: %InstrId{module: "Demo", func: "#{function}", arity: 1, idx: index},
        at_source: nil,
        related: []
      }
    end

    test "findings alike at one instruction of a helper are the first, the others its frames" do
      written =
        Inlined.written([["Demo:a/1#4", "h", "5", "0", "3"], ["Demo:b/1#7", "h", "5", "0", "6"]])

      [one] = Inlined.once([finding(:a, 4), finding(:b, 7)], written)
      assert one.mfa == {Demo, :a, 1}
      assert [%{label: label, mfa: {Demo, :b, 1}}] = one.related
      assert label == Inlined.label()
    end

    test "another kind, another instruction of the helper, and a caller's own instruction stand apart" do
      written =
        Inlined.written([
          ["Demo:a/1#4", "h", "5", "0", "3"],
          ["Demo:b/1#7", "h", "5", "0", "6"],
          ["Demo:c/1#2", "h", "4", "0", "2"],
          # Read through a second helper: no instruction of its own.
          ["Demo:d/1#9", "h", "5", "1", "8"]
        ])

      findings = [
        finding(:a, 4),
        finding(:b, 7, "another"),
        finding(:c, 2),
        finding(:d, 9),
        finding(:e, 1)
      ]

      assert Inlined.once(findings, written) == findings
    end
  end

  describe "without/2" do
    alias Argus.Located

    # A finding of its own frame and place, at line `index`.
    defp placed(function, index) do
      frame = %{
        label: "its own frame",
        module: Demo,
        mfa: {Demo, function, 1},
        instr: nil,
        to_instr: nil,
        to_block: nil,
        at_source: nil
      }

      finding =
        Map.merge(finding(function, index), %{related: [frame], to_instr: nil, to_block: nil})

      %Located{
        finding: finding,
        file: "lib/demo.ex",
        line: index,
        end_line: nil,
        related: [%{file: "lib/demo.ex", line: 100 + index, end_line: nil}]
      }
    end

    # The callers folded as the query folds them, with each frame's place.
    defp folded(callers) do
      placed = for {function, index} <- callers, do: placed(function, index)

      written =
        Inlined.written(for {f, i} <- callers, do: ["Demo:#{f}/1##{i}", "h", "5", "0", "3"])

      [finding] = Inlined.once(Enum.map(placed, & &1.finding), written)

      %{
        hd(placed)
        | finding: finding,
          related:
            hd(placed).related ++
              for(one <- tl(placed), do: Map.take(one, [:file, :line, :end_line]))
      }
    end

    # Ignoring is by caller, whichever came first: what is left reported
    # is the callers nobody ignored, each at its own line, and nothing at
    # all only when every caller is ignored.
    property "a folded finding is left out at the callers ignored, and at no other" do
      check all(
              count <- integer(1..5),
              ignored <- list_of(boolean(), length: count)
            ) do
        callers = for index <- 1..count, do: {:"caller_#{index}", index}
        located = folded(callers)

        out =
          for {{function, _index}, true} <- Enum.zip(callers, ignored), do: {Demo, function, 1}

        result = Inlined.without(located, &(&1.mfa in out))

        expected =
          for {function, index} <- callers, {Demo, function, 1} not in out, do: {function, index}

        case expected do
          [] ->
            assert result == nil

          [{function, index} | rest] ->
            assert result.finding.mfa == {Demo, function, 1}
            assert result.line == index
            assert result.finding.instr.idx == index

            callers_left =
              for {%{label: label, mfa: {Demo, function, 1}}, place} <-
                    Enum.zip(result.finding.related, result.related),
                  label == Inlined.label(),
                  do: {function, place.line}

            assert callers_left == rest
            assert length(result.finding.related) == length(result.related)

            assert Enum.map(Inlined.places(result.finding), & &1.mfa) ==
                     for({function, _index} <- expected, do: {Demo, function, 1})
        end
      end
    end

    test "a finding of one caller is left out or stands whole" do
      located = placed(:only, 3)
      assert Inlined.without(located, fn _place -> false end) == located
      assert Inlined.without(located, fn _place -> true end) == nil
    end
  end

  describe "the report" do
    alias Argus.Located

    test "ignoring the first caller reports the helper's call at the next" do
      callers = [a: 4, b: 7]
      located = folded(callers)

      finding =
        Map.merge(located.finding, %{
          detail: "a detail",
          help: [],
          at_label: nil,
          provenance: :structural,
          confidence: nil
        })

      result = %{unsafe_input: {:ok, [%{located | finding: finding}]}}
      config = fn ignore -> Argus.Config.load(ignore: [findings: ignore]) end

      assert [%{line: 4}] = Argus.Report.build(result, config.([]), File.cwd!())

      assert [%{line: 7}] =
               Argus.Report.build(result, config.([{:unsafe_input, {Demo, :a, 1}}]), File.cwd!())

      assert [] =
               Argus.Report.build(
                 result,
                 config.([{:unsafe_input, {Demo, :a, 1}}, {:unsafe_input, {Demo, :b, 1}}]),
                 File.cwd!()
               )

      # An entry for a folded caller left something out: it is not unused.
      driven = %Argus.Driver.Result{located: result, notices: [], changed?: false}

      for {entry, unused?} <- [
            {{:unsafe_input, {Demo, :b, 1}}, false},
            {{:unsafe_input, {Demo, :go, 1}}, true}
          ] do
        kinds =
          driven
          |> Argus.Report.Notice.from_result(config.([entry]), File.cwd!())
          |> Enum.map(& &1.kind)

        assert :unused_ignore in kinds == unused?
      end
    end
  end
end
