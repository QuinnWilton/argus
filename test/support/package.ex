defmodule Argus.Test.Package.Rules do
  @moduledoc """
  The program of a package of the suite's own (`Argus.Test.Package`):
  each function's shape, by kind, in one relation, with an option of
  its own (the least arity that is wide).
  """
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  input at_least(arity: number)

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
  A second analysis module over the same rule module, with the same
  rows: the two share one written program and one solve.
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

defmodule Argus.Test.Package.Kinds do
  @moduledoc """
  The suite's package's program as its user sees it: one module, which
  reports each row of the shared relation under the name of its kind.
  `optional:` names the names that run only when asked for.
  """

  @behaviour Argus.Analysis

  alias Argus.Test.Package.Shapes

  @names [wide_shapes: "wide functions", nullary_shapes: "nullary functions"]

  @impl true
  def name, do: :shape_kinds

  @impl true
  def description, do: "functions by the kind of their shape"

  @impl true
  def analyses(options) do
    optional = Keyword.get(options, :optional, [])
    for {name, doc} <- @names, do: {name, doc: doc, default: name not in optional}
  end

  @impl true
  defdelegate rules, to: Shapes

  @impl true
  defdelegate extractors, to: Shapes

  @impl true
  defdelegate inputs, to: Shapes

  @impl true
  defdelegate output_relations, to: Shapes

  @impl true
  def finding(:shape, [_func, kind, _arity] = row),
    do: {String.to_existing_atom(kind <> "_shapes"), Shapes.finding(:shape, row)}

  @impl true
  defdelegate kind(relation, row), to: Shapes
end

defmodule Argus.Test.Package do
  @moduledoc """
  The suite's package, as its user names it: its one program, and two
  options in the user's own words. `wide_from:` is the least arity that
  is wide, which it turns into its rules' rows; `optional:` is the names
  that run only when asked for, which its analysis module reads.
  """

  @behaviour Argus.Package

  @impl true
  def analyses(options) do
    _ = options!(options)
    [Argus.Test.Package.Kinds]
  end

  @impl true
  def inputs(options), do: %{at_least: [[options!(options)[:wide_from]]]}

  defp options!(options), do: Keyword.validate!(options, wide_from: 3, optional: [])
end
