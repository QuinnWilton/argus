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
end
