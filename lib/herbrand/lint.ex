defmodule Herbrand.Lint do
  @moduledoc """
  A project's own checks of its programs: what `Herbrand.Check` cannot
  know to ask, because it is the project's rule and not the language's.
  "No analysis reads the instruction relation." "Reachability is written
  once, as a component." "Every input is one an earlier program wrote."

  A lint is a module with this behaviour. It is handed linked programs,
  each with where every statement was written, and answers
  `Herbrand.Diagnostic`s like the checker's own: a code of the project's
  choosing, a span at the rule at fault (`span/3`), a line of help.

      defmodule MyApp.Lints do
        @behaviour Herbrand.Lint

        alias Herbrand.{Diagnostic, IR, Lint}

        @impl true
        def program(%{linked: linked}) do
          for {%IR.Rule{body: body}, index} <- Enum.with_index(linked.program.statements),
              Enum.any?(body, &match?(%IR.Atom{relation: "instruction"}, &1)) do
            %Diagnostic{
              severity: :error,
              code: "MY001",
              message: "this rule reads `instruction`",
              span: Lint.span(linked, [index], "instruction"),
              help: "read a relation derived from it once, in the first stage"
            }
          end
        end
      end

  ## Registering a lint

  A program names its lints where it is declared:

      defmodule MyApp.Reachability do
        use Herbrand.Program, entry: MyApp.Rules.Reach, lints: [MyApp.Lints]
      end

  `Herbrand.Program.check/1` runs each one's `c:program/1` on the linked
  program, once the program has no error of its own, and the `:herbrand`
  compiler reports what they find with everything else. A lint that
  defines `c:project/1` is handed, once a build, every program that
  names it (`Herbrand.Program.check_project/1`): a check of how the
  programs fit together.

  There is nothing else to configure and nothing global: a lint runs
  for the programs that name it.

  ## What a lint may read

  The compiler keeps what a lint found for as long as the programs it
  was handed, and the lint's own module, are unchanged. A lint that
  reads anything else (another module's table, a file) says so with
  `c:fingerprint/0`, a term that changes when that does: its results
  are kept while the fingerprint stands too.
  """

  alias Herbrand.Diagnostic
  alias Herbrand.Diagnostic.Span
  alias Herbrand.IR
  alias Herbrand.Link.Linked
  alias Herbrand.Link.Origins

  @typedoc """
  A program as a lint is handed it: its program module, its name in
  reports, its entry module, and the linked program.
  """
  @type program :: %{
          module: module(),
          name: String.t(),
          entry: module(),
          linked: Linked.t()
        }

  @doc "What is wrong with one program."
  @callback program(program()) :: [Diagnostic.t()]

  @doc "What is wrong with the programs together: every program that names the lint."
  @callback project([program()]) :: [Diagnostic.t()]

  @doc "What the lint's answers depend on beside the programs and its own code."
  @callback fingerprint() :: term()

  @optional_callbacks program: 1, project: 1, fingerprint: 0

  @doc """
  The span of the node at `id` in a linked program (a statement `[index]`,
  or a node below it), pointing at `token` on its line: `nil` for a
  program with no record of where it was written.
  """
  @spec span(Linked.t(), IR.id(), String.t() | nil) :: Span.t() | nil
  def span(linked, id, token \\ nil)
  def span(%Linked{origins: nil}, _id, _token), do: nil

  def span(%Linked{origins: %Origins{} = origins}, id, token) do
    case Origins.place(origins, id) do
      nil ->
        nil

      %{file: file, line: line, module: module, until: until} ->
        %Span{file: file, line: line, module: module, token: token, until: until}
    end
  end

  @doc """
  The rule module the top-level statement at `index` of a linked program
  was written in, or `nil` for a program with no record of it.
  """
  @spec written_in(Linked.t(), non_neg_integer()) :: module() | nil
  def written_in(%Linked{origins: nil}, _index), do: nil

  def written_in(%Linked{origins: %Origins{statements: statements}}, index)
      when is_integer(index) and index >= 0 and index < tuple_size(statements) do
    {module, _id} = elem(statements, index)
    module
  end

  @doc """
  Every relation a rule's body reads, through negation, disjunction and
  aggregates, each once, in the order first read.
  """
  @spec reads(IR.Rule.t()) :: [String.t()]
  def reads(%IR.Rule{body: body}), do: body |> Enum.flat_map(&literal_reads/1) |> Enum.uniq()

  defp literal_reads(%IR.Atom{relation: relation, args: args}),
    do: [relation | args_reads(args)]

  defp literal_reads(%IR.Not{literal: literal}), do: literal_reads(literal)

  defp literal_reads(%IR.Or{alternatives: alternatives}),
    do: Enum.flat_map(alternatives, fn literals -> Enum.flat_map(literals, &literal_reads/1) end)

  defp literal_reads(%{left: left, right: right}), do: expr_reads(left) ++ expr_reads(right)

  defp args_reads({:named, named}),
    do: Enum.flat_map(named, fn {_field, value} -> expr_reads(value) end)

  defp args_reads(args), do: Enum.flat_map(args, &expr_reads/1)

  defp expr_reads(%IR.Aggregate{target: target, body: body}),
    do: ((target && expr_reads(target)) || []) ++ Enum.flat_map(body, &literal_reads/1)

  defp expr_reads(%IR.BinOp{left: left, right: right}), do: expr_reads(left) ++ expr_reads(right)
  defp expr_reads(%IR.Call{args: args}), do: Enum.flat_map(args, &expr_reads/1)
  defp expr_reads(%IR.Tuple{elements: elements}), do: Enum.flat_map(elements, &expr_reads/1)
  defp expr_reads(%IR.Cast{expr: inner}), do: expr_reads(inner)

  defp expr_reads(%struct{} = term) when struct in [IR.Construct, IR.Cons],
    do: term |> IR.parts() |> Enum.flat_map(&expr_reads/1)

  defp expr_reads(_other), do: []

  @doc """
  Every function a rule calls by name (`to_string`, `strlen`, and `cat`
  for `a <> b`), in its heads and its body, each once.
  """
  @spec calls(IR.Rule.t()) :: [String.t()]
  def calls(%IR.Rule{heads: heads, body: body}) do
    (Enum.flat_map(heads, &args_calls(&1.args)) ++ Enum.flat_map(body, &literal_calls/1))
    |> Enum.uniq()
  end

  defp literal_calls(%IR.Atom{args: args}), do: args_calls(args)
  defp literal_calls(%IR.Not{literal: literal}), do: literal_calls(literal)

  defp literal_calls(%IR.Or{alternatives: alternatives}),
    do: Enum.flat_map(alternatives, fn literals -> Enum.flat_map(literals, &literal_calls/1) end)

  defp literal_calls(%{left: left, right: right}), do: expr_calls(left) ++ expr_calls(right)

  defp args_calls({:named, named}),
    do: Enum.flat_map(named, fn {_field, value} -> expr_calls(value) end)

  defp args_calls(args), do: Enum.flat_map(args, &expr_calls/1)

  defp expr_calls(%IR.Call{name: name, args: args}),
    do: [name | Enum.flat_map(args, &expr_calls/1)]

  defp expr_calls(%IR.Aggregate{target: target, body: body}),
    do: ((target && expr_calls(target)) || []) ++ Enum.flat_map(body, &literal_calls/1)

  defp expr_calls(%IR.BinOp{left: left, right: right}), do: expr_calls(left) ++ expr_calls(right)
  defp expr_calls(%IR.Tuple{elements: elements}), do: Enum.flat_map(elements, &expr_calls/1)
  defp expr_calls(%IR.Cast{expr: inner}), do: expr_calls(inner)

  defp expr_calls(%struct{} = term) when struct in [IR.Construct, IR.Cons],
    do: term |> IR.parts() |> Enum.flat_map(&expr_calls/1)

  defp expr_calls(_other), do: []

  @doc """
  The identity a lint's results are kept under: its module's compiled
  code and its `c:fingerprint/0`, if it has one. `nil` for a module that
  cannot be loaded.
  """
  @spec identity(module()) :: term()
  def identity(lint) when is_atom(lint) do
    if Code.ensure_loaded?(lint) do
      fingerprint = if function_exported?(lint, :fingerprint, 0), do: lint.fingerprint()
      {lint.module_info(:md5), fingerprint}
    end
  end
end
