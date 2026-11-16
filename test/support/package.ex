defmodule Argus.Test.Package.Rules do
  @moduledoc """
  The program of a package of the suite's own (`Argus.Test.Package`):
  each function's shape, by kind, in one relation, with an option of
  its own (the least arity that is wide).
  """
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  relation at_least(arity: number), mode: :mutable
  input at_least

  relation shape(func: func_id, kind: symbol, arity: number)
  output shape

  rule shape(f, "wide", n) do
    function_def(func: f, arity: n)
    at_least(least)
    n >= least
  end

  rule shape(f, "nullary", 0) do
    function_def(func: f, arity: 0)
  end
end

defmodule Argus.Test.Package.Shapes do
  @moduledoc """
  An analysis of the suite's package: every shape its program finds.
  On the code path of every peer (`Argus.Test.Peer`), as a dependency's
  analysis is on a project's.
  """

  @behaviour Argus.Analysis

  alias Argus.Findings

  @impl true
  def name, do: :shapes

  @impl true
  def description, do: "functions by their shape"

  @impl true
  def rules, do: Argus.Test.Package.Rules

  @impl true
  def extractors, do: []

  @impl true
  def inputs, do: %{at_least: [[3]]}

  @impl true
  def output_relations do
    [
      %{
        name: :shape,
        fields: [
          {:func, :func_id, "the function"},
          {:kind, :symbol, "its shape"},
          {:arity, :number, "its arity"}
        ],
        doc: "A function of a shape."
      }
    ]
  end

  @impl true
  def finding(:shape, [func, kind, arity]) do
    Findings.new(:info, "A #{kind} function", "#{func} takes #{arity} arguments.",
      at: Findings.at_func(func)
    )
  end

  @impl true
  def kind(:shape, [_func, kind, _arity]), do: kind
end

defmodule Argus.Test.Package.Arities do
  @moduledoc """
  A second analysis of the suite's package over the same program, with
  the same options: the two share one written program and one solve.
  """

  @behaviour Argus.Analysis

  alias Argus.Findings
  alias Argus.Test.Package.Shapes

  @impl true
  def name, do: :arities

  @impl true
  def description, do: "functions by their arity"

  @impl true
  defdelegate rules, to: Shapes

  @impl true
  defdelegate extractors, to: Shapes

  @impl true
  defdelegate inputs, to: Shapes

  @impl true
  defdelegate output_relations, to: Shapes

  @impl true
  def finding(:shape, [func, _kind, arity]) do
    Findings.new(:info, "A function of #{arity}", "#{func} takes #{arity} arguments.",
      at: Findings.at_func(func)
    )
  end
end

for {module, name, kind} <- [{Wide, :wide_shapes, "wide"}, {Nullary, :nullary_shapes, "nullary"}] do
  defmodule Module.concat(Argus.Test.Package, module) do
    @moduledoc """
    A category of the suite's package by a column's value: the rows of
    the shared relation that are of its kind, and no other's.
    """

    @behaviour Argus.Analysis

    alias Argus.Test.Package.Shapes

    @kind kind

    @impl true
    def name, do: unquote(name)

    @impl true
    def description, do: "#{@kind} functions"

    @impl true
    defdelegate rules, to: Shapes

    @impl true
    defdelegate extractors, to: Shapes

    @impl true
    defdelegate inputs, to: Shapes

    @impl true
    defdelegate output_relations, to: Shapes

    @impl true
    def finding(:shape, [_func, @kind, _arity] = row), do: Shapes.finding(:shape, row)
    def finding(:shape, _another_kind), do: :skip

    @impl true
    defdelegate kind(relation, row), to: Shapes
  end
end

defmodule Argus.Test.Package do
  @moduledoc """
  The suite's package, as its user names it: its categories by kind,
  and one option in the user's own words (`wide_from:`, the least arity
  that is wide), which it turns into its rules' rows.
  """

  @behaviour Argus.Package

  @impl true
  def analyses(options) do
    _ = Keyword.validate!(options, wide_from: 3)
    [Argus.Test.Package.Wide, Argus.Test.Package.Nullary]
  end

  @impl true
  def inputs(options) do
    options = Keyword.validate!(options, wide_from: 3)
    %{at_least: [[options[:wide_from]]]}
  end
end

defmodule Argus.Test.Package.Optional do
  @moduledoc """
  The suite's package with an analysis that runs only when asked for:
  it offers both categories, and runs the wide one where none is named
  (or, with `only_named: true`, none at all).
  """

  @behaviour Argus.Package

  alias Argus.Test.Package

  @impl true
  def analyses(options) do
    _ = options!(options)
    [Package.Wide, Package.Nullary]
  end

  @impl true
  def default(options) do
    if options!(options)[:only_named], do: [], else: [Package.Wide]
  end

  @impl true
  def inputs(options), do: %{at_least: [[options!(options)[:wide_from]]]}

  defp options!(options), do: Keyword.validate!(options, wide_from: 3, only_named: false)
end
