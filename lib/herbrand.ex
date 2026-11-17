defmodule Herbrand do
  @moduledoc """
  Typed Datalog written as Elixir modules: a language, a checker, a
  reference engine, and the lowering that lets FlowLog run the same
  programs.

  Herbrand is pure Elixir. It starts no process, reads no configuration,
  and builds no engine. A program can be written, checked and solved
  with this package alone; a host that owns a FlowLog engine runs the
  same program incrementally.

  ## Writing rules

  A rule module holds declarations and rules (`Herbrand.Rules`):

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

  Modules `include` one another, and a program is the modules reached
  from an entry (`Herbrand.Program`):

      defmodule MyApp.Reachability do
        use Herbrand.Program, entry: MyApp.Rules.Reach
      end

  The statement macros are written without parentheses. A project's
  `.formatter.exs` takes them from the package:

      [import_deps: [:herbrand], ...]

  What a program means, row for row, is `docs/herbrand/semantics.md`
  ("The meaning of a Herbrand program").

  ## Checking

  Add the `:herbrand` compiler after the compilers that build the
  modules (`Mix.Tasks.Compile.Herbrand`):

      def project do
        [compilers: Mix.compilers() ++ [:herbrand], ...]
      end

  `mix compile` then links and checks every program the project
  defines, and reports each fault as a compiler diagnostic at the rule
  it is in, with the code `Herbrand.Check` lists (`H0401`, `H0311`, ...).

  By hand, `Herbrand.Program.check/1` checks a program module, and
  `Herbrand.Check.check/2` a linked program:

      MyApp.Rules.Reach |> Herbrand.Link.trace!() |> Herbrand.Check.check()
      #=> {:ok, %Herbrand.Elaborated{}} or {:error, diagnostics}

  A program the checker accepts comes back elaborated
  (`Herbrand.Elaborated`), which is what everything after the checker
  reads: the reference engine, lowering, FlowLog's preparation. Each
  fault is a `Herbrand.Diagnostic`; `Herbrand.Diagnostic.format/2`
  prints one as a source frame.

  ## Running on the reference engine

  `Herbrand.Reference.solve/3` solves a linked program over its inputs'
  rows. It is the written semantics made to run: slow, and the answer
  every other engine is held to.

      program = Herbrand.Link.link!(MyApp.Rules.Reach)

      Herbrand.Reference.solve(program, %{"edge" => [["a", "b"], ["b", "c"]]})
      #=> {:ok, %{"reaches" => [["a", "b"], ["a", "c"], ["b", "c"]]}}

  ## Running on FlowLog

  FlowLog (https://github.com/flowlog-rs/flowlog) is an incremental
  Datalog engine. Herbrand holds everything about running on it but the
  engine: `Herbrand.FlowLog.prepare/2` lowers a program to the features
  FlowLog has and writes its text and manifest,
  `Herbrand.FlowLog.inputs/2` writes the inputs' rows as the engine
  reads them, and `Herbrand.FlowLog.answer/2` reads what the engine
  wrote back as the program's answer, in the shape the reference engine
  answers in.

  The engine is a host's. argus, the analyzer Herbrand was written for,
  builds and keeps FlowLog engines, and solves a program in one call,
  `Argus.FlowLog.solve(program, inputs, opts)`, which is those three
  functions around one run of its engine.

  ## What is promised

  Herbrand is 0.x, and its modules are in three tiers.

  **Stable.** What a rule author and a host call. A change that breaks a
  caller of these is a new minor version, and is in the changelog:

    * `Herbrand.Rules` and its statement macros, and what a rule module
      answers (`__herbrand__/1`);
    * `Herbrand.Program`, `Herbrand.Program.Manifest`;
    * `Herbrand.Link`, `Herbrand.Link.Linked`, `Herbrand.Link.Error`;
    * `Herbrand.Check.check/2`, `Herbrand.Check.diagnostics/2` and
      `Herbrand.Check.errors?/1`, `Herbrand.Elaborated`, the diagnostic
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
    * `Herbrand.Pass` (`lower/3`, `flat_name/1`), `Herbrand.Lowered` and
      `Herbrand.Values`;
    * `Herbrand.FlowLog.Emit`, FlowLog's text of a lowered program;
    * `Herbrand.Dl.Parser` and `Herbrand.Dl.Printer`, FlowLog's text
      read as a program and a program written as rule modules;
    * `Herbrand.Conformance`, the cases an engine is held to;
    * `Herbrand.Nominal` and `mix herbrand.nominal`.

  **Internal.** Every module with no documentation: the checker's parts,
  the passes, the reference engine's plan and values. They change
  without notice.
  """
end
