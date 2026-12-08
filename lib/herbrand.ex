defmodule Herbrand do
  @moduledoc """
  Typed Datalog written as Elixir modules: a language, a checker, a
  reference engine, and the lowering that lets FlowLog run the same
  programs.

  Herbrand is pure Elixir. It starts no process, reads no configuration,
  and builds no engine. A program can be written, checked and solved
  with this package alone; a host that owns a FlowLog engine runs the
  same program incrementally.

  ## 1. Write rules

  A rule module holds declarations and rules (`Herbrand.Rules`, which
  says every statement):

      defmodule MyApp.Rules.Reach do
        use Herbrand.Rules

        input edge(from: symbol, to: symbol)

        @doc "Every node `to` that `from` reaches."
        relation reaches(from: symbol, to: symbol)
        output reaches

        rule reaches(f, t), do: edge(f, t)

        rule reaches(f, t) do
          reaches(f, m)
          edge(m, t)
        end
      end

  Modules `include` one another. The statement macros are written
  without parentheses, and a project's `.formatter.exs` takes them from
  the package that brings Herbrand, which exports them. That is
  `:herbrand` where the project depends on Herbrand itself:

      [import_deps: [:herbrand], ...]

  and `:argus_beam` where the project has Herbrand from argus, which
  ships the same modules. A project depends on one of the two, never
  both: each defines every `Herbrand.*` module.

  What a program means, row for row, is `docs/herbrand/semantics.md`
  ("The meaning of a Herbrand program").

  ## 2. Check them

  `check/2` links a rule module with what it includes and checks the
  program:

      Herbrand.check(MyApp.Rules.Reach)
      #=> {:ok, %Herbrand.Elaborated{}} or {:error, diagnostics}

  Each fault is a `Herbrand.Diagnostic`, with a code, the place it is
  at, and what to write instead; `Herbrand.Diagnostic.format/2` prints
  one as a source frame, and `explain/1` says what a code means, with a
  program that shows it. Every code is in one table,
  `Herbrand.Diagnostic.Codes`.

  A program the checker accepts comes back elaborated
  (`Herbrand.Elaborated`), which is what everything after the checker
  reads: the reference engine, lowering, FlowLog's preparation.

  ## 3. Solve them

  `solve/3` checks a program and solves it over its inputs' rows, on the
  reference engine (`Herbrand.Reference`): the written semantics made to
  run, slow, and the answer every other engine is held to.

      Herbrand.solve(MyApp.Rules.Reach, %{edge: [["a", "b"], ["b", "c"]]})
      #=> {:ok, %{"reaches" => [["a", "b"], ["a", "c"], ["b", "c"]]}}

  A solve answers the relations the program declares outputs. To find
  why an output holds a row or lacks one, ask for the relations it was
  derived from, with no edit of the rules: `relations: :all` answers
  every relation an output depends on, and a list of names those
  relations and the outputs (`Herbrand.Elaborated.answering/2`).

      Herbrand.solve(MyApp.Rules.Reach, inputs, relations: [:frontier])
      #=> {:ok, %{"reaches" => [...], "frontier" => [...]}}

  ## 4. Make it a project's

  A program a project ships is declared once (`Herbrand.Program`), by
  the rule module it is linked from:

      defmodule MyApp.Reachability do
        use Herbrand.Program, entry: MyApp.Rules.Reach
      end

  Add the `:herbrand` compiler after the compilers that build the
  modules (`Mix.Tasks.Compile.Herbrand`):

      def project do
        [compilers: Mix.compilers() ++ [:herbrand], ...]
      end

  `mix compile` then links and checks every program the project
  defines, and reports each fault as a compiler diagnostic at the rule
  it is in. `Herbrand.Lint` is a project's own checks of its programs.

  A program module holds its options and none of its rules: every call
  links the rule modules as the VM holds them, so an edited rule is
  solved by the next call. A host that keeps a solve's answer keeps it
  by the program's identity, `Herbrand.Program.digest/1`, which moves
  when any statement of any module the program links does. The
  program module's own `module_info(:md5)` does not.

  ## 5. Run on FlowLog

  FlowLog (https://github.com/flowlog-rs/flowlog) is an incremental
  Datalog engine. Herbrand holds everything about running on it but the
  engine: `Herbrand.FlowLog.prepare/1` checks a program as one an
  engine hosts, lowers it to the features FlowLog has and writes its
  text and manifest,
  `Herbrand.FlowLog.inputs/2` writes the inputs' rows as the engine
  reads them, and `Herbrand.FlowLog.answer/2` reads what the engine
  wrote back as the program's answer, in the shape the reference engine
  answers in.

  The engine is a host's, and nothing here builds or runs one. argus
  (the package `argus_beam`), the analyzer Herbrand was written for, is
  such a host: it builds and keeps FlowLog engines, and its
  `Argus.FlowLog.solve(program, inputs, opts)` is those three functions
  around one run of its engine. That function is argus's, and is there
  only in a project that depends on argus.

  ## Which engines

  Herbrand targets FlowLog, and says so: the program as data
  (`Herbrand.IR`) is FlowLog's dialect with the features FlowLog lacks
  added to it, what `Herbrand.Dl.Parser` reads and
  `Herbrand.FlowLog.Emit` writes is FlowLog's text, and each lowering
  pass exists because FlowLog does not hold a feature. There is no
  engine behaviour to implement, because there are not two engines to
  abstract over: the reference engine evaluates a program in this
  process, and a FlowLog engine is a process a host keeps.

  What another engine needs is here all the same, as two things that
  do not name FlowLog. `Herbrand.Pass.lower/2` lowers for whatever
  holds the features it is given, so an engine that holds preferences,
  say, is given them. And `Herbrand.Conformance` is the contract: an
  engine's own test file runs every case its features cover with one
  line, and a case the engine is known to get wrong carries a pin for
  it.

  ## What is promised

  Herbrand is 0.x, and its modules are in three tiers.

  **Stable.** What a rule author and a host call. A change that breaks a
  caller of these is a new minor version, and is in the changelog:

    * `check/2`, `check!/2`, `solve/3` and `explain/1` here, and
      `Herbrand.Check.Error`;
    * `Herbrand.Rules` and its statement macros, and what a rule module
      answers (`__herbrand__/1`);
    * `Herbrand.Program`, `Herbrand.Program.Manifest`;
    * `Herbrand.Link`, `Herbrand.Link.Linked`, `Herbrand.Link.Origins`,
      `Herbrand.Link.Error`;
    * `Herbrand.Check.diagnostics/2` and `Herbrand.Check.errors?/1`,
      `Herbrand.Check.elaborate/2` (what `check/2` here calls, for a
      program built as data), `Herbrand.Elaborated`, the diagnostic
      codes (`Herbrand.Diagnostic.Codes`: a code keeps its meaning), and
      `Herbrand.Diagnostic`;
    * `Herbrand.Reference.solve/3`;
    * `Herbrand.FlowLog`;
    * `Herbrand.Lint`, the behaviour of a project's own checks;
    * the `:herbrand` Mix compiler.

  **Documented, not promised.** Data and tools whose shape follows the
  language, so that a release that adds to the language may change
  them. Each says so in its documentation. A caller pins `~> 0.1.0`:

    * `Herbrand.IR`, the program as data;
    * `Herbrand.Vocabulary`, the language's words as data: its
      statements and their options, its types, operators and built-in
      functions;
    * `Herbrand.Pass` (`lower/2`, `flat_name/1`), `Herbrand.Lowered`,
      `Herbrand.Values` and `Herbrand.Values.Schema`;
    * `Herbrand.FlowLog.Emit`, FlowLog's text of a lowered program;
    * `Herbrand.Dl.Parser` and `Herbrand.Dl.Printer`, FlowLog's text
      read as a program and a program written as rule modules;
    * `Herbrand.Conformance`, the cases an engine is held to;
    * `Herbrand.Souffle`, a value as Soufflé prints it, for a port
      from Soufflé;
    * `Herbrand.Nominal` and `mix herbrand.nominal`.

  **Internal.** Every module with no documentation: the checker's parts,
  the passes, the reference engine's plan and values. They change
  without notice.
  """

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Elaborated
  alias Herbrand.Link
  alias Herbrand.Link.Linked
  alias Herbrand.Program
  alias Herbrand.Reference

  @typedoc """
  A program to check or to solve: a rule module (`Herbrand.Rules`),
  linked with what it includes; a program module (`Herbrand.Program`),
  linked from its entry and checked as it declares; rule modules
  linked already; or a whole program built as data
  (`Herbrand.IR.Program`).
  """
  @type program :: module() | Linked.t() | Herbrand.IR.Program.t()

  @typedoc """
  Rows for a program's inputs, by relation: each row a list of its
  columns' values, as `Herbrand.Reference.solve/3` takes one. A relation
  is named by an atom or a string.
  """
  @type inputs :: %{optional(atom() | String.t()) => [Reference.row()]}

  @doc """
  A program linked and checked: the program elaborated, with its
  warnings (`Herbrand.Elaborated`), or every diagnostic of a program
  that has an error.

  Rule modules that do not link are answered as a program's faults are:
  one diagnostic, with the code of what stopped them.

  The options (`t:Herbrand.Check.option/0`):
  `interface: false` for a program no engine is to host, `complete:
  true` for one whose every relation is derived or given, and `:of`
  for whose diagnostics to answer: the program's own by default (those
  at the rule modules of its entry's application, and at no library's
  it includes), `of: :all` for every module's. `relations:` asks the
  program for more than its outputs, `:all` or a list of names: the
  program elaborated is then the one that declares each relation asked
  for an output, checked as that program
  (`Herbrand.Elaborated.answering/2`). A program module is checked
  with what it declares, where the options do not say otherwise. Its
  lints are the project's check, `Herbrand.Program.check/1`.

  Raises `ArgumentError` for a module that is neither a rule module nor
  a program module, and for an option that is none of those.
  """
  @spec check(program(), [Check.option()]) :: {:ok, Elaborated.t()} | {:error, [Diagnostic.t()]}
  def check(program, opts \\ [])

  def check(%Linked{} = linked, opts) when is_list(opts), do: Check.elaborate(linked, opts)

  def check(%Herbrand.IR.Program{} = program, opts) when is_list(opts),
    do: Check.elaborate(program, opts)

  def check(module, opts) when is_atom(module) and is_list(opts) do
    {entry, declared} = declared!(module)

    case Link.trace(entry) do
      {:ok, linked} -> Check.elaborate(linked, Keyword.merge(declared, opts))
      {:error, %Link.Error{} = error} -> {:error, [Check.link_error(error)]}
    end
  end

  @doc """
  `check/2` for a caller that has no use for a refused program: the
  program elaborated, or `Herbrand.Check.Error` raised with every
  diagnostic of the check. Rule modules that do not link raise it too,
  with the one diagnostic of what stopped them.

      elaborated = Herbrand.check!(MyApp.Rules.Reach)
  """
  @spec check!(program(), [Check.option()]) :: Elaborated.t()
  def check!(program, opts \\ []) when is_list(opts) do
    case check(program, opts) do
      {:ok, elaborated} -> elaborated
      {:error, diagnostics} -> raise Check.Error.new(entry(program), diagnostics)
    end
  end

  defp entry(%Linked{entry: entry}), do: entry
  defp entry(%Herbrand.IR.Program{}), do: nil
  defp entry(module) when is_atom(module), do: elem(declared!(module), 0)

  # The module a program is linked from, and what the program declares
  # of its check.
  defp declared!(module) do
    cond do
      Program.program?(module) ->
        %{entry: entry, interface: interface, complete: complete} = module.__herbrand_program__()
        {entry, [interface: interface, complete: complete]}

      Herbrand.Rules.rules?(module) ->
        {module, []}

      true ->
        raise ArgumentError,
              "#{inspect(module)} is neither a rule module (`use Herbrand.Rules`) nor a " <>
                "program module (`use Herbrand.Program`)"
    end
  end

  @doc """
  A program checked and solved on the reference engine over its inputs'
  rows: what `Herbrand.Reference.solve/3` answers (`{:ok, rows}` by
  output relation, or the limit or bound a solve stopped at), or
  `{:error, diagnostics}` for a program the checker refuses.

      Herbrand.solve(MyApp.Rules.Reach, %{edge: [["a", "b"]]})
      #=> {:ok, %{"reaches" => [["a", "b"]]}}

  The reference engine hosts any program that checks, so the program is
  checked with `interface: false`: it need have no input, and its
  columns may be of any type. An elaborated program (`check/2`'s) is
  solved as it is. The options are the reference engine's
  (`t:Herbrand.Reference.option/0`). An input named twice, once by an
  atom and once by a string, is refused as the reference engine refuses
  rows that are none of an input's (`:bad_input`).

  `relations:` asks for more than the outputs, to read what a program
  derived on its way to them (`t:Herbrand.Elaborated.relations/0`):

      Herbrand.solve(MyApp.Rules.Reach, inputs, relations: :all)
      #=> {:ok, %{"edge" => [...], "frontier" => [...], "reaches" => [...]}}

  Each relation is answered as the written program defines it, in the
  rows an output is answered in, and the outputs' rows are the ones
  they were (`Herbrand.Elaborated.answering/2` says what can be asked
  for). A program that is checked here is checked as the one that
  declares those relations outputs, so a relation asked for whose
  rules no engine solves is `{:error, diagnostics}`. A name the program
  does not have raises `ArgumentError`, with the nearest it has.
  """
  @spec solve(program() | Elaborated.t(), inputs(), [Reference.option()]) ::
          {:ok, Reference.rows()}
          | {:limit, Reference.exceeded()}
          | {:bound, String.t()}
          | {:error, Reference.Error.t() | [Diagnostic.t()]}
  def solve(program, inputs, opts \\ [])

  def solve(%Elaborated{} = elaborated, inputs, opts) when is_map(inputs) and is_list(opts) do
    named = for {name, rows} <- inputs, do: {to_string(name), rows}
    counts = named |> Enum.map(&elem(&1, 0)) |> Enum.frequencies()

    # A relation named by an atom and by a string is given twice: one
    # of the two would be dropped, and nothing would say which.
    case Enum.find(Enum.sort(counts), fn {_name, count} -> count > 1 end) do
      nil ->
        Reference.solve(elaborated, Map.new(named), opts)

      {twice, _count} ->
        {:error,
         %Reference.Error{
           kind: :bad_input,
           message:
             "rows are given for `#{twice}` twice, by an atom and by a string: name each " <>
               "input once"
         }}
    end
  end

  def solve(program, inputs, opts) when is_map(inputs) and is_list(opts) do
    # The relations asked for are the check's to hold, where there is a
    # check: a relation no output depends on is checked as an output
    # before it is solved as one. What is no keyword list is the
    # reference engine's to refuse.
    {relations, opts} =
      if Keyword.keyword?(opts),
        do: Keyword.pop(opts, :relations, :outputs),
        else: {:outputs, opts}

    with {:ok, elaborated} <- check(program, interface: false, relations: relations),
         do: solve(elaborated, inputs, opts)
  end

  @doc """
  What a diagnostic code means, as text: what it says, why, what to
  write instead, and a program that shows it
  (`Herbrand.Diagnostic.Codes.explain/1`).

      IO.puts(Herbrand.explain("H0101"))

  Raises `ArgumentError` for a code that is not Herbrand's.
  """
  @spec explain(String.t() | atom()) :: String.t()
  defdelegate explain(code), to: Herbrand.Diagnostic.Codes
end
