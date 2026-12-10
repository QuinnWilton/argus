defmodule Argus.TiersTest do
  @moduledoc """
  The public surface, held: which of argus's modules are documented
  (`Argus`, "What is the API"), and that what is documented names no
  type of a module that is not.

  A module added without a decision fails here: it is either listed, by
  who calls it, or says `@moduledoc false` and keeps its documentation
  as a comment. Herbrand's own modules are held by `Herbrand.TiersTest`.
  """

  use ExUnit.Case, async: true

  # What a project runs and configures.
  @running [
    Argus,
    Argus.Config,
    Argus.ConfigError,
    Argus.Env,
    Argus.Offline,
    Argus.Priors,
    Argus.Store,
    Mix.Tasks.Argus,
    Mix.Tasks.Argus.Debug,
    Mix.Tasks.Argus.Facts,
    Mix.Tasks.Argus.Flowlog,
    Mix.Tasks.Argus.Gc,
    Mix.Tasks.Argus.Priors,
    Mix.Tasks.Compile.Argus
  ]

  # What a script or a tool reads back.
  @findings [
    Argus.Driver,
    Argus.Driver.Result,
    Argus.Findings,
    Argus.FlowLog.Refusal,
    Argus.Located,
    Argus.MissingRelationError,
    Argus.Report,
    Argus.Report.Entry,
    Argus.Report.Json,
    Argus.Report.Notice,
    Argus.Report.Pentiment,
    Argus.Report.Text
  ]

  # What a package of analyses implements and calls. The helpers an
  # extractor asks the bytecode with (`Argus.Extractor.*`) are held by
  # their prefix, as the rule modules and the schema are.
  @writing [
    Argus.Analysis,
    Argus.Cfg,
    Argus.Cfg.Block,
    Argus.Cfg.Function,
    Argus.Cfg.Walk,
    Argus.Debug,
    Argus.Extractor,
    Argus.FlowLog,
    Argus.Instr,
    Argus.InstrId,
    Argus.Package,
    Argus.Rules,
    Argus.Schema
  ]

  # What a reader of raw facts calls.
  @reading [
    Argus.Facts,
    Argus.Facts.Diff,
    Argus.Facts.Format,
    Argus.FactsDir,
    Argus.Pipeline,
    Argus.Transcript.Function,
    Argus.Tsv,
    Argus.Values,
    Argus.Values.Renaming
  ]

  # The design review: what a project runs (`mix argus.design`, the
  # presubmit rules, the analysis), the baseline it keeps, and the parts
  # a tool reads back.
  @reviewing [
    Argus.Design,
    Argus.Design.Analysis,
    Argus.Design.Config,
    Argus.Design.Presubmit,
    Argus.Design.Project,
    Argus.Design.Ratchet,
    Argus.Design.Report,
    Argus.Design.Rules,
    Argus.Design.Sources,
    Mix.Tasks.Argus.Design
  ]

  # The tasks of work on argus itself: compiled from `dev/`, and what
  # `mix help` prints for them is their documentation.
  @working [
    Mix.Tasks.Argus.Changes,
    Mix.Tasks.Argus.Corpus,
    Mix.Tasks.Argus.Coverage,
    Mix.Tasks.Argus.Gen.Rules
  ]

  # Namespaces documented whole: a rule author reads every rule module
  # and every schema module, and an extractor calls every helper.
  @namespaces ["Argus.Rules.", "Argus.Schema.", "Argus.Extractor."]

  # Every module compiled from `lib/` and `dev/`: a test build holds the
  # fixtures and the tests' support beside them, which are no part of
  # the surface.
  defp modules do
    {:ok, modules} = :application.get_key(:argus_beam, :modules)
    root = File.cwd!()

    for module <- modules,
        source = module.module_info(:compile)[:source] |> List.to_string(),
        Path.relative_to(source, root) =~ ~r{^(lib|dev)/},
        do: module
  end

  defp herbrand?(module) do
    inspect(module) in ["Herbrand", "Mix.Tasks.Compile.Herbrand", "Mix.Tasks.Herbrand.Nominal"] or
      String.starts_with?(inspect(module), "Herbrand.")
  end

  defp docs(module) do
    {:docs_v1, _annotation, _language, _format, moduledoc, _meta, docs} = Code.fetch_docs(module)
    {moduledoc, docs}
  end

  defp documented?(module), do: is_map(elem(docs(module), 0))

  test "the documented modules are the ones listed, and the namespaces documented whole" do
    documented =
      for module <- modules(),
          not herbrand?(module),
          documented?(module),
          not String.starts_with?(inspect(module), @namespaces),
          do: module

    assert Enum.sort(documented) ==
             Enum.sort(@running ++ @findings ++ @writing ++ @reading ++ @reviewing ++ @working)
  end

  test "every other module is internal: it says `@moduledoc false`" do
    for module <- modules(), not herbrand?(module), not documented?(module) do
      assert elem(docs(module), 0) == :hidden,
             "#{inspect(module)} has neither documentation nor `@moduledoc false`"
    end
  end

  test "a namespace documented whole hides no module" do
    hidden =
      for module <- modules(),
          String.starts_with?(inspect(module), @namespaces),
          not documented?(module),
          do: module

    assert hidden == []
  end

  # ── What a documented module names ─────────────────────────────────

  # The names a module's documentation shows: its functions and macros
  # that are not `@doc false`, its callbacks, and its types that are
  # neither private nor `@typedoc false`.
  defp shown(module) do
    {_moduledoc, docs} = docs(module)

    for {{kind, name, arity}, _line, _signature, doc, _meta} <- docs,
        doc != :hidden,
        into: MapSet.new(),
        do: {kind(kind), name, arity}
  end

  defp kind(kind) when kind in [:function, :macro], do: :function
  defp kind(kind) when kind in [:callback, :macrocallback], do: :callback
  defp kind(:type), do: :type

  defp fetch(fetched) do
    case fetched do
      {:ok, found} -> found
      :error -> []
    end
  end

  # Each shown spec, callback and type of a module with its definition:
  # an opaque type's is its own business, and shows nothing.
  defp definitions(module) do
    shown = shown(module)

    specs =
      for {{name, arity}, definition} <- fetch(Code.Typespec.fetch_specs(module)),
          {:function, name, arity} in shown,
          do: {"#{name}/#{arity}", definition}

    callbacks =
      for {{name, arity}, definition} <- fetch(Code.Typespec.fetch_callbacks(module)),
          {:callback, name, arity} in shown,
          do: {"c:#{name}/#{arity}", definition}

    types =
      for {:type, {name, definition, args}} <- fetch(Code.Typespec.fetch_types(module)),
          {:type, name, length(args)} in shown,
          do: {"t:#{name}/#{length(args)}", definition}

    specs ++ callbacks ++ types
  end

  # The types a definition names: another module's, or the module's own.
  defp named(module, definition) do
    case definition do
      {:remote_type, _, [{:atom, _, remote}, {:atom, _, name}, args]} ->
        [{remote, name, length(args)} | named(module, args)]

      {:user_type, _, name, args} ->
        [{module, name, length(args)} | named(module, args)]

      tuple when is_tuple(tuple) ->
        named(module, Tuple.to_list(tuple))

      list when is_list(list) ->
        Enum.flat_map(list, &named(module, &1))

      _other ->
        []
    end
  end

  test "what a documented module shows names only types that are shown" do
    ours = MapSet.new(modules())
    public = for module <- ours, documented?(module), into: %{}, do: {module, shown(module)}

    faults =
      for {module, _shown} <- public,
          {what, definition} <- definitions(module),
          {remote, name, arity} <- Enum.uniq(named(module, definition)),
          remote in ours,
          not (is_map_key(public, remote) and {:type, name, arity} in public[remote]),
          do: "#{inspect(module)}.#{what} names t:#{inspect(remote)}.#{name}/#{arity}"

    assert Enum.sort(faults) == []
  end
end
