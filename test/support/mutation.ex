defmodule Argus.Test.Mutation do
  @moduledoc """
  Mutants of argus's rules, one change each: a rule dropped, a body
  literal dropped, a negation flipped. A mutant no test notices is a
  rule or a literal no test holds, which is either rule text nothing
  needs or a program nobody wrote a test with
  (`test/mutation/rule_mutation_test.exs` runs them and reports).

  A mutant is made from a rule module's source, not from the lowered
  program: its statement is found in the module's file, changed, and
  the module compiled again under a name of the mutant's own, with
  every module between it and the analysis's root compiled again to
  include the copy. The root's copy is then a rule module argus solves
  as any other (`{:rules, module}`). A change the checker refuses (a
  variable left unbound, a relation left with no rule) is no mutant:
  it is counted as stillborn and not run.
  """

  @typedoc "What a mutant changes in its rule."
  @type op ::
          :drop_rule | {:drop_literal, non_neg_integer()} | {:flip_negation, non_neg_integer()}

  @typedoc """
  A mutant: the module and the statement it changes (the statement's
  place among the module's, and its line), how, and the rule's head
  and the changed literal as written, to say it by.
  """
  @type t :: %{
          module: module(),
          statement: non_neg_integer(),
          line: pos_integer(),
          op: op(),
          head: String.t(),
          literal: String.t() | nil,
          priors?: boolean()
        }

  @doc "The rule module a built-in analysis's program is linked from."
  @spec root(atom()) :: module()
  def root(analysis),
    do: Module.concat(Argus.Rules.Analyses, Macro.camelize(Atom.to_string(analysis)))

  @doc """
  The rule modules `root` reaches by its includes, itself among them,
  each with the modules it includes.
  """
  @spec reach(module()) :: %{module() => [module()]}
  def reach(root), do: reach([root], %{})

  defp reach([], seen), do: seen

  defp reach([module | rest], seen) do
    if Map.has_key?(seen, module) do
      reach(rest, seen)
    else
      includes = module.__herbrand__(:includes)
      reach(includes ++ rest, Map.put(seen, module, includes))
    end
  end

  @doc """
  The modules of `root`'s reach that are the analysis's own: the root
  and the modules named under it. The shared library every analysis
  includes is not mutated through one analysis.
  """
  @spec own(module()) :: [module()]
  def own(root) do
    prefix = Atom.to_string(root) <> "."

    root
    |> reach()
    |> Map.keys()
    |> Enum.filter(&(&1 == root or String.starts_with?(Atom.to_string(&1), prefix)))
    |> Enum.sort()
  end

  @doc "Every mutant of `module`'s rules, in the order of its statements."
  @spec mutants(module()) :: [t()]
  def mutants(module) do
    {_meta, statements} = definition(module)

    for {{:rule, meta, args}, index} <- Enum.with_index(statements),
        {heads, _opts, lines} = rule_parts(args),
        {op, literal} <- ops(lines) do
      %{
        module: module,
        statement: index,
        line: Keyword.get(meta, :line, 0),
        op: op,
        head: heads |> List.wrap() |> Enum.map_join(", ", &Macro.to_string/1),
        literal: literal && Macro.to_string(literal),
        priors?: Enum.any?(lines, &(Macro.to_string(&1) =~ "prior_"))
      }
    end
  end

  defp ops(lines) do
    [{:drop_rule, nil}] ++
      for(
        {line, index} <- Enum.with_index(lines),
        length(lines) > 1,
        do: {{:drop_literal, index}, line}
      ) ++
      for {{:not, _meta, [_positive]} = line, index} <- Enum.with_index(lines),
          do: {{:flip_negation, index}, line}
  end

  # A rule's heads, its options and its body's lines.
  defp rule_parts([heads, opts]) when is_list(opts) do
    {body, opts} = Keyword.pop!(opts, :do)
    {heads, opts, lines(body)}
  end

  defp rule_parts([heads, opts, [do: body]]), do: {heads, opts, lines(body)}

  defp lines({:__block__, _meta, lines}), do: lines
  defp lines(line), do: [line]

  defp rule_form(meta, heads, opts, lines) do
    body =
      case lines do
        [line] -> line
        lines -> {:__block__, [], lines}
      end

    {:rule, meta, [heads, opts, [do: body]]}
  end

  # The statements of `module`'s `defmodule` in its source file.
  defp definition(module) do
    file = module.__herbrand__(:file)
    wanted = Module.split(module)
    {:ok, ast} = file |> File.read!() |> Code.string_to_quoted(file: file)

    {_ast, found} =
      Macro.prewalk(ast, nil, fn
        {:defmodule, meta, [{:__aliases__, _, parts}, [do: body]]} = node, nil ->
          if Enum.map(parts, &Atom.to_string/1) == wanted,
            do: {node, {meta, lines(body)}},
            else: {node, nil}

        node, found ->
          {node, found}
      end)

    found || raise ArgumentError, "no `defmodule #{inspect(module)}` in #{file}"
  end

  @doc """
  Compiles `mutant` into a copy of `root`'s program: the mutant's
  module with its statement changed, and each module of `root`'s
  reach that includes it, directly or not, with its includes pointed
  at the copies. `tag` names the copies (`Argus.Mutant.<tag>.…`).

  `{:ok, root_copy, copies}`: the rule module to solve, and every
  module made, for `purge/1`. `{:stillborn, message}` where the
  compiler or the checker refuses the changed module.
  """
  @spec compile(t() | :none, module(), String.t()) ::
          {:ok, module(), [module()]} | {:stillborn, String.t()}
  def compile(mutant, root, tag) do
    includes = reach(root)
    target = if mutant == :none, do: root, else: mutant.module

    # The modules to copy: those the target is reached from, in an
    # order that compiles a module after the copies it includes.
    affected = includes |> Map.keys() |> Enum.filter(&reaches?(&1, target, includes))
    order = Enum.sort_by(affected, &depth(&1, target, includes))
    renamed = Map.new(affected, &{&1, Module.concat([Argus.Mutant, tag | Module.split(&1)])})

    Enum.reduce_while(order, {:ok, []}, fn module, {:ok, made} ->
      {meta, statements} = definition(module)

      statements =
        statements
        |> change(if(mutant != :none and module == mutant.module, do: mutant))
        |> Enum.map(&reinclude(&1, renamed))

      copy = Map.fetch!(renamed, module)

      ast =
        {:defmodule, meta,
         [
           {:__aliases__, [alias: false], copy |> Module.split() |> Enum.map(&String.to_atom/1)},
           [do: {:__block__, [], statements}]
         ]}

      case compile_quoted(ast, module.__herbrand__(:file)) do
        :ok ->
          {:cont, {:ok, [copy | made]}}

        {:error, message} ->
          purge(made)
          {:halt, {:stillborn, message}}
      end
    end)
    |> case do
      {:ok, made} -> {:ok, Map.fetch!(renamed, root), made}
      stillborn -> stillborn
    end
  end

  defp compile_quoted(ast, file) do
    {result, _diagnostics} =
      Code.with_diagnostics(fn ->
        try do
          Code.compile_quoted(ast, file)
          :ok
        rescue
          error -> {:error, Exception.message(error)}
        catch
          kind, reason -> {:error, Exception.format_banner(kind, reason)}
        end
      end)

    result
  end

  defp reaches?(module, module, _includes), do: true

  defp reaches?(module, target, includes),
    do: Enum.any?(Map.fetch!(includes, module), &reaches?(&1, target, includes))

  # How long the longest chain of includes from `module` down to
  # `target` is: a module is deeper than every copy it includes.
  defp depth(module, module, _includes), do: 0

  defp depth(module, target, includes) do
    includes
    |> Map.fetch!(module)
    |> Enum.filter(&reaches?(&1, target, includes))
    |> Enum.map(&(depth(&1, target, includes) + 1))
    |> Enum.max()
  end

  defp change(statements, nil), do: statements

  defp change(statements, %{statement: index, op: op}) do
    {:rule, meta, args} = Enum.at(statements, index)
    {heads, opts, lines} = rule_parts(args)

    case op do
      :drop_rule ->
        List.delete_at(statements, index)

      {:drop_literal, at} ->
        List.replace_at(
          statements,
          index,
          rule_form(meta, heads, opts, List.delete_at(lines, at))
        )

      {:flip_negation, at} ->
        {:not, _meta, [positive]} = Enum.at(lines, at)

        List.replace_at(
          statements,
          index,
          rule_form(meta, heads, opts, List.replace_at(lines, at, positive))
        )
    end
  end

  defp reinclude({:include, meta, [{:__aliases__, _, parts} = name]}, renamed) do
    case Map.fetch(renamed, Module.concat(parts)) do
      {:ok, copy} ->
        {:include, meta,
         [{:__aliases__, [alias: false], copy |> Module.split() |> Enum.map(&String.to_atom/1)}]}

      :error ->
        {:include, meta, [name]}
    end
  end

  defp reinclude(statement, _renamed), do: statement

  @doc "Unloads the modules a mutant was compiled into."
  @spec purge([module()]) :: :ok
  def purge(modules) do
    # Deleted, then purged: a module only deleted stays as old code,
    # and its literals with it, and a run of a thousand mutants fills
    # the VM's literal area.
    for module <- modules do
      :code.delete(module)
      :code.purge(module)
    end

    :ok
  end

  @doc """
  What `analysis` reports of `beams` when its program is the rule
  module `rules` (a mutant's root, or the root's unchanged copy): the
  findings its rows are built into, or `{:error, reason}` where the
  program does not run.
  """
  @spec findings(atom(), module(), [Path.t()], keyword()) ::
          {:ok, [Argus.Findings.finding()]} | {:error, term()}
  def findings(analysis, rules, beams, opts) do
    {:ok, module} = Argus.Analysis.Catalog.fetch(analysis)

    with {:ok, rows} <- Argus.analyze(Enum.sort(beams), {:rules, rules}, opts) do
      {built, _failures} = Argus.Findings.Build.build(module, rows)
      {:ok, for(finding <- built, do: Map.put(finding, :analysis, analysis))}
    end
  end

  @doc "A mutant as one line: where it is, what it does, and to which rule."
  @spec describe(t()) :: String.t()
  def describe(%{module: module, line: line, op: op, head: head, literal: literal}) do
    what =
      case op do
        :drop_rule -> "drop the rule"
        {:drop_literal, _at} -> "drop `#{oneline(literal)}` from"
        {:flip_negation, _at} -> "assert `#{oneline(literal)}` in"
      end

    "#{Path.relative_to_cwd(module.__herbrand__(:file))}:#{line}: #{what} #{oneline(head)}"
  end

  defp oneline(text), do: text |> String.split() |> Enum.join(" ")
end
