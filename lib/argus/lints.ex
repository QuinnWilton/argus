defmodule Argus.Lints do
  @moduledoc false

  # argus's own rules about its Datalog rules, checked on every build over
  # the linked programs (`Herbrand.Lint`): each a diagnostic at the rule
  # at fault, as the checker's own.
  #
  #   * `A003` — a rule written in an analysis recurses over the call
  #     graph itself: its body reads `call_edge` or `closure_def` and its
  #     own head. Reachability over the call graph is written once, as the
  #     components of `Argus.Rules.Clientlib.Reach`, which bound it; an
  #     analysis seeds an instance and does not write a closure of its own
  #     (closure ownership is `Argus.Rules.Clientlib.Closures`).
  #   * `A004` — a rule calls `to_number` or `substr`: it reads structure
  #     back out of text. Both are partial, and a rule derives no row
  #     from text its function has no value for, on every engine
  #     (`docs/herbrand/semantics.md`, "Expressions with no value"): the
  #     solve goes on, and a fact spelled another way than the rule
  #     expects is dropped without a word, so the analysis reports less
  #     and says nothing. The structure belongs in a column or a union
  #     value, which the extractor that knew it writes.
  #   * `A005` — a program reads a relation only the in-process passes
  #     read (`Argus.Schema.in_process_only/0`, `instruction` among them).
  #     A facts directory leaves those out, and `instruction` moves with
  #     every edit to any function's body: an analysis that read it would
  #     solve again on each.
  #   * `A006` — a module declares a relation of `Argus.Schema` by hand. A
  #     fact's columns are positional, so a declaration out of step with
  #     the schema joins the wrong values without a word. The generated
  #     modules declare them (`mix argus.gen.rules`).
  #
  # `Argus.Lints.Closure` checks how the programs fit together. Every
  # program argus ships names both (`Argus.Programs`).

  @behaviour Herbrand.Lint

  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Lint

  @call_graph ~w(call_edge closure_def)
  @partial_functors ~w(to_number substr)

  @impl Herbrand.Lint
  def program(%{linked: linked}) do
    rules = rules(linked)
    call_graph_recursion(linked, rules) ++ partial_functors(linked, rules)
  end

  @impl Herbrand.Lint
  def project(programs) do
    Enum.flat_map(programs, &in_process_reads/1) ++ Enum.flat_map(programs, &schema_redeclared/1)
  end

  @impl Herbrand.Lint
  def fingerprint do
    {Argus.Schema.names(), Argus.Schema.in_process_only(), generated_modules()}
  end

  @doc """
  Every rule of a linked program with its id: a top-level rule's
  `[index]`, a component's rule's `[index, member]`.
  """
  @spec rules(Herbrand.Link.Linked.t()) :: [{IR.Rule.t(), IR.id()}]
  def rules(linked) do
    linked.program.statements
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {%IR.Rule{} = rule, index} ->
        [{rule, [index]}]

      {%IR.Component{body: body}, index} ->
        for {%IR.Rule{} = rule, member} <- Enum.with_index(body), do: {rule, [index, member]}

      _other ->
        []
    end)
  end

  # ---------------------------------------------------------------------------
  # A003: an analysis's own closure over the call graph
  # ---------------------------------------------------------------------------

  defp call_graph_recursion(linked, rules) do
    for {rule, [index | _] = id} <- rules,
        analysis_module?(Lint.written_in(linked, index)),
        reads = Lint.reads(rule),
        over = Enum.find(reads, &(&1 in @call_graph)),
        head = Enum.find(rule.heads, &(&1.relation in reads)) do
      %Diagnostic{
        severity: :error,
        code: "A003",
        message: "`#{head.relation}` recurses over `#{over}` in an analysis",
        span: Lint.span(linked, id, head.relation),
        label: "this rule reads `#{over}` and its own head",
        notes: [
          "reachability over the call graph is written once, bounded, as the components " <>
            "of Argus.Rules.Clientlib.Reach"
        ],
        help: "seed an instance of a reach component instead of writing the closure here"
      }
    end
  end

  defp analysis_module?(nil), do: false

  defp analysis_module?(module),
    do: String.starts_with?(Atom.to_string(module), "Elixir.Argus.Rules.Analyses.")

  # ---------------------------------------------------------------------------
  # A004: structure parsed back out of text
  # ---------------------------------------------------------------------------

  defp partial_functors(linked, rules) do
    for {rule, id} <- rules,
        functor <- Lint.calls(rule),
        functor in @partial_functors do
      %Diagnostic{
        severity: :error,
        code: "A004",
        message:
          "this rule calls `#{functor}`, which reads structure back out of text and has " <>
            "no value for text it cannot read",
        span: Lint.span(linked, id, functor),
        notes: [
          "a rule derives no row from a value that does not exist, and says nothing: a " <>
            "fact spelled another way than the rule expects is dropped, not refused"
        ],
        help: "encode the structure as a column instead of parsing it back out of a string"
      }
    end
  end

  # ---------------------------------------------------------------------------
  # A005: a program reading an in-process-only relation
  # ---------------------------------------------------------------------------

  defp in_process_reads(%{name: name, linked: linked}) do
    in_process = MapSet.new(Argus.Schema.in_process_only(), &Atom.to_string/1)
    manifest = Herbrand.Program.manifest!(linked.program)
    rules = rules(linked)

    for %{name: relation} <- manifest.inputs, MapSet.member?(in_process, relation) do
      # The first rule that reads it: where to stop reading it.
      id =
        Enum.find_value(rules, fn {rule, id} -> relation in Lint.reads(rule) and id end) ||
          declaration(linked, relation)

      %Diagnostic{
        severity: :error,
        code: "A005",
        message:
          "the `#{name}` program reads `#{relation}`, which only the in-process passes read",
        span: id && Lint.span(linked, id, relation),
        notes: [
          "a facts directory leaves the relation out (Argus.Schema.in_process_only/0), and " <>
            "an analysis that reads it solves again on every edit to a function's body"
        ],
        help: "read a relation a stage derives from it, or stop reading it"
      }
    end
  end

  # ---------------------------------------------------------------------------
  # A006: a schema relation declared by hand
  # ---------------------------------------------------------------------------

  defp schema_redeclared(%{linked: linked}) do
    schema = MapSet.new(Argus.Schema.names(), &Atom.to_string/1)
    generated = generated_modules()

    for {%IR.Relation{name: relation}, index} <- Enum.with_index(linked.program.statements),
        MapSet.member?(schema, relation),
        module = Lint.written_in(linked, index),
        module not in generated do
      %Diagnostic{
        severity: :error,
        code: "A006",
        message: "`#{relation}` is a relation of Argus.Schema, declared here by hand",
        span: Lint.span(linked, [index], relation),
        notes: [
          "a fact's columns are positional: a declaration out of step with the schema " <>
            "joins the wrong values, and nothing says so"
        ],
        help:
          "include the generated module that declares it " <>
            "(#{Enum.map_join(generated, ", ", &inspect/1)})"
      }
    end
  end

  # The modules `mix argus.gen.rules` writes from the schema.
  defp generated_modules do
    for {_layer, module} <- Argus.Rules.generated(), do: module
  end

  defp declaration(linked, relation) do
    Enum.find_value(Enum.with_index(linked.program.statements), fn
      {%IR.Relation{name: ^relation}, index} -> [index]
      _other -> nil
    end)
  end
end
