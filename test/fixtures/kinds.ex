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

  @doc """
  `analysis`'s findings over `modules`. The analysis must not degrade, and
  no extraction step may fail on a module: a failed step costs its rows
  and nothing else (`Argus.Findings`, `extraction_errors`), so a fixture
  whose extractor raised would be held only by the findings it lost.
  """
  @spec found([module()], atom()) :: found()
  def found(modules, analysis) do
    assert {:ok, %Argus.Findings{degraded: [], extraction_errors: [], findings: findings}} =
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

  @typedoc "The decoded rows of a program's outputs, by relation."
  @type rows :: %{String.t() => [[term()]]}

  @doc """
  The rows of each output of `rules` over `modules`, decoded: a function
  is its ID, a value its term. `rules` is a rule module of the test's
  own that includes the modules it asks about and names the relations
  as outputs; it is how a test holds a relation no finding shows.

      defmodule Rules do
        use Herbrand.Rules

        include Argus.Rules.Analyses.Mailbox
        include Argus.Rules.Clientlib.Runs

        output once_clause
      end
  """
  @spec rows([module()], module()) :: rows()
  def rows(modules, rules) do
    assert {:ok, rows} = Memo.analyze(modules, {:rules, rules})
    rows
  end

  @doc """
  The rows of `relation` that name `module` in some column: the module,
  a function of it or an instruction of it, alone or inside a value.
  """
  @spec rows_of(rows(), String.t(), module()) :: [[term()]]
  def rows_of(rows, relation, module) do
    name = inspect(module)
    rows |> Map.fetch!(relation) |> Enum.filter(fn row -> Enum.any?(row, &names?(&1, name)) end)
  end

  defp names?(cell, name) when is_binary(cell),
    do: cell == name or String.starts_with?(cell, name <> ":")

  defp names?(cell, name) when is_tuple(cell),
    do: cell |> Tuple.to_list() |> Enum.any?(&names?(&1, name))

  defp names?(_cell, _name), do: false

  @doc "A function's ID, as a decoded row holds it."
  @spec func(module(), atom(), arity()) :: String.t()
  def func(module, name, arity), do: "#{inspect(module)}:#{name}/#{arity}"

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
