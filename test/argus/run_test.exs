defmodule Argus.RunTest do
  use ExUnit.Case, async: true

  doctest Argus.Run
end

defmodule Argus.RunFactsTest do
  @moduledoc """
  `Argus.FactsDir.extract/3` writes, in every file of a relation
  the producers extract, the rows `Argus.Pipeline.extract/2` gives for
  the producers the analyses run (the base, the call-argument extractor
  and each analysis's own): `line_info` among them, the imprecision
  trace only for `:coverage`. Relations are sets. Both read a module
  through its transcript (`Argus.Transcript`), so a label has the same
  number, its function's own, on either path.

  Held of both readings of a module (`Argus.Pipeline.Forwarders`): a run
  writes the modules as the analyses read them, and as compiled with
  `inline_helpers: false`, and each is the pipeline's reading of that
  name.
  """

  use ExUnit.Case, async: true

  alias Argus.Analysis
  alias Argus.Test.Fixtures.PidFlow

  @modules [Argus.Test.Fixtures.EtsBounded, Argus.Test.Fixtures.MissingRow, :gen_server] ++
             for(
               name <- ~w(SafeCall UserA UserB TargetA TargetB),
               do: Module.concat(PidFlow, name)
             )

  defp file_rows(dir, relation) do
    case File.read(Path.join(dir, "#{relation}.facts")) do
      {:ok, content} -> content |> Argus.Tsv.decode() |> Enum.sort()
      {:error, reason} -> flunk("#{relation}.facts: #{inspect(reason)}")
    end
  end

  defp extractors(analyses) do
    for(
      {:ok, module} <- Enum.map(analyses, &Analysis.fetch_module/1),
      e <- module.extractors(),
      do: e
    )
    |> then(&Enum.uniq([Argus.Extractors.Arguments | &1]))
  end

  for {analyses, inline?} <- [
        {[:startup, :races], true},
        {[:coverage], true},
        {[:mailbox, :ets, :effects], true},
        {[:mailbox, :ets, :effects], false}
      ] do
    @tag :flowlog
    test "for #{inspect(analyses)}, helpers #{if inline?, do: "read in place", else: "as compiled"}, " <>
           "every file holds the pipeline's rows" do
      analyses = unquote(analyses)
      inline? = unquote(inline?)

      {:ok, dir} = Argus.FactsDir.extract(@modules, analyses, inline_helpers: inline?)

      {:ok, facts} =
        Argus.Pipeline.extract(@modules,
          extractors: extractors(analyses),
          trace_imprecision: :coverage in analyses,
          inline_helpers: inline?
        )

      # The two readings differ on these modules, or the second run says
      # nothing the first did not.
      assert Map.get(facts, :inlined, []) != [] == inline?

      try do
        derived =
          Argus.FactsDir.stage0_relations() ++
            Argus.FactsDir.arguments_relations() ++
            Argus.FactsDir.points_to_relations() ++ Argus.FactsDir.values_relations()

        differing =
          for relation <- Argus.Schema.names() -- Argus.Schema.in_process_only(),
              Atom.to_string(relation) not in derived,
              MapSet.new(file_rows(dir, relation)) != MapSet.new(Map.get(facts, relation, [])),
              do: relation

        assert differing == []
        assert file_rows(dir, :line_info) != []
        # The host records a value it could not read only for the
        # coverage analysis. Stage 0 says the same of the calls it
        # derives in a relation of its own, whoever asks.
        if :coverage in analyses do
          assert file_rows(dir, :imprecision) ++ file_rows(dir, :call_imprecision) != []
        else
          assert file_rows(dir, :imprecision) == []
        end
      after
        File.rm_rf!(Path.dirname(dir))
      end
    end
  end
end
