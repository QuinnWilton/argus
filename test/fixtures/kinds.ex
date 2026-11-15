defmodule Argus.Test.Kinds do
  @moduledoc """
  What a behaviour test of a fixture says: this module's function is
  reported as this kind of finding (`t:Argus.Findings.kind/0`), and this
  near-identical one is not. A kind is a stable name, so such a test
  quotes no prose and breaks only when whether the pattern is reported
  changes.

      setup_all do
        %{found: Kinds.found(Kinds.nested(Fixtures.TransactionEffects), :effects)}
      end

      test "a lock taken inside the transaction", %{found: found} do
        assert_reports found, LocksInside, {:save, 1}, "effect_in_context/node"
        refute_reports found, LocksAfter
      end
  """

  import ExUnit.Assertions

  alias Argus.Test.Memo

  @typedoc "The findings of one analysis over a set of fixture modules."
  @type found :: [Argus.Findings.finding()]

  @doc "The modules nested under the fixture module `parent`, and `parent`."
  @spec nested(module()) :: [module()]
  def nested(parent) do
    {:ok, modules} = :application.get_key(:argus_beam, :modules)
    prefix = Atom.to_string(parent) <> "."

    modules
    |> Enum.filter(&(&1 == parent or String.starts_with?(Atom.to_string(&1), prefix)))
    |> Enum.sort()
  end

  @doc "`analysis`'s findings over `modules`; the analysis must not degrade."
  @spec found([module()], atom()) :: found()
  def found(modules, analysis) do
    assert {:ok, %Argus.Findings{degraded: [], findings: findings}} =
             Memo.run_analyses(modules, analyses: [analysis])

    findings
  end

  @doc "The kinds reported at `module`, at its function `{name, arity}` when one is given."
  @spec kinds(found(), module(), {atom(), arity()} | :any) :: [Argus.Findings.kind()]
  def kinds(found, module, function \\ :any) do
    for %{mfa: {^module, name, arity}, kind: kind} <- found,
        function == :any or function == {name, arity},
        uniq: true,
        do: kind
  end

  @doc "The findings of `kind` at `module`'s function."
  @spec of_kind(found(), module(), {atom(), arity()}, Argus.Findings.kind()) :: found()
  def of_kind(found, module, {name, arity}, kind) do
    for %{mfa: {^module, ^name, ^arity}, kind: ^kind} = finding <- found, do: finding
  end

  @doc "Holds that `module`'s function `{name, arity}` is reported as `kind`; returns the finding."
  @spec assert_reports(found(), module(), {atom(), arity()}, Argus.Findings.kind()) ::
          Argus.Findings.finding()
  def assert_reports(found, module, function, kind) do
    case of_kind(found, module, function, kind) do
      [finding | _] ->
        finding

      [] ->
        flunk(
          "#{inspect(module)}.#{elem(function, 0)}/#{elem(function, 1)} is not reported as " <>
            "#{kind}; the module is reported as #{inspect(report(found, module))}"
        )
    end
  end

  @doc """
  Holds that nothing in `module` is reported: as `kind` when one is given
  (a prefix, so `"sink_reachable/atom"` holds of every reach and entry),
  else at all.
  """
  @spec refute_reports(found(), module(), Argus.Findings.kind() | :any) :: :ok
  def refute_reports(found, module, kind \\ :any) do
    reported =
      for {function, reported} <- report(found, module),
          kind == :any or reported == kind or String.starts_with?(reported, kind <> "/"),
          do: {function, reported}

    assert reported == [], "#{inspect(module)} is reported: #{inspect(reported)}"
    :ok
  end

  @doc "Holds that a related frame of `finding` is in `module`."
  @spec assert_frame_in(Argus.Findings.finding(), module()) :: :ok
  def assert_frame_in(finding, module) do
    modules = for %{module: module} <- finding.related, uniq: true, do: module

    assert module in modules,
           "no frame of the finding is in #{inspect(module)}: #{inspect(modules)}"

    :ok
  end

  defp report(found, module) do
    for %{mfa: {^module, name, arity}, kind: kind} <- found, uniq: true, do: {{name, arity}, kind}
  end
end
