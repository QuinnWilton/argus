defmodule Herbrand.Check do
  @moduledoc """
  Checks a whole program: what FlowLog would refuse, found before FlowLog
  is asked, and said where the rule was written.

  `check/2` is a pure function of a linked program
  (`Herbrand.Link.Linked`): it starts no process and reads no file. It
  instantiates the program's components (`Herbrand.Program.instantiate/1`)
  and checks the flat program, so a component's rule is checked once for
  each instance it is made in, against the relations it resolves to
  there.

  ## What is an error

  An error is what FlowLog rejects, and one thing more (`H042`): the
  checks follow FlowLog's own stages, on the rules as FlowLog rewrites
  them (`Herbrand.Check.Normal`).

    * **Names and declarations** — `H001` a relation that is not
      declared; `H003` the wrong number of arguments; `H007` components
      that do not hold together; `H010` a relation declared twice; `H011`
      an unknown, repeated or recursive type; `H020` a lattice column
      that is not the relation's only one, or not over numbers or
      strings; `H021` an input that is not what an engine can read;
      `H022` a directive given twice; `H023` a program with no output, or
      whose inputs and outputs an engine cannot exchange; `H024` a fact
      that is not constants.
    * **Types** (`Herbrand.Check.Types`) — `H012` a variable used at two
      types; `H013` a constant of the wrong kind; `H014` an integer too
      wide for its column; `H015` a comparison, `H016` arithmetic and
      `H017` a function call over the wrong types; `H018` a tuple of the
      wrong shape; `H019` a head value of the wrong type; `H025` an
      aggregate of what is not a number. Of nominal subtypes: `H026` two
      of them meeting in one variable; `H027` two of them compared;
      `H028` a head column given its parent type or another subtype;
      `H029` a cast between types of different representations; `H180` a
      sealed subtype (`made_by: [...]`) given a value by a rule's cast
      or constant outside the relations that make it, or a computed
      value. A fact states a constant of one freely.
    * **Safety** (`Herbrand.Check.Safety`) — `H030` a head variable and
      `H031` a negated or compared variable that nothing binds; `H032` a
      rule with no positive atom; `H033` a `_` where a value is needed;
      `H034` an aggregate's variable bound in the wrong place; `H035` a
      computed value in a negated atom, or in a field of a term there or
      in an atom of an aggregate, and a record that a term holds read
      whole by such an atom.
    * **Stratification** (`Herbrand.Check.Stratify`) — `H040` a negation
      and `H041` an aggregate inside its own recursion.

    * **Monotone lattice reads** (`Herbrand.Check.Monotone`) — `H042` a
      lattice value read inside the recursion that derives it in a way
      a better value undoes. FlowLog accepts such a program and may
      never finish solving it; the semantics give it no meaning
      (`docs/herbrand/semantics.md`).

    * **Preference and witnesses** (`Herbrand.Check.Features`) — what
      the two features ask beyond FlowLog's rules for the program they
      lower to. `H070` a preference grouped by what is no column;
      `H071` a preference on a relation with a lattice or witness
      column; `H072` a rule in a later tier that derives an input;
      `H073` a rule in a later tier of a relation with no preference;
      `H074` a relation with a preference derived inside a recursion
      that nothing below the recursion decides;
      `H080` a witness column with no lattice column beside it, or of
      a type with no order; `H081` witness columns on an input; `H082`
      a witness read inside its own recursion otherwise than by
      carrying it; `H090` a relation named as lowering names another's
      parts (`Herbrand.Pass`).

    * **Union values and lists** — `H100` a union or list type that is
      not declared whole: with no constructor, a constructor the
      union declares twice, a field named twice, in a component,
      written in place where a type is named, or given a subtype;
      `H101` a term of no constructor or of the wrong number of
      fields, `H102` a term where another type is held and `H103` an
      order, arithmetic, a string function, an aggregate, a lattice or
      a witness column over a value (`Herbrand.Check.Types`); `H104` a
      term of a negated atom that names a variable nothing else binds
      (`Herbrand.Check.Safety`); `H105` a list's `max:` that is not
      from 1 to 254, a `bound:` of no value, and a `bound:` on a type
      that is neither a union nor a list; `H107` a term whose
      constructor two unions declare, in a place that asks for neither
      (`Herbrand.Values.Resolve`); `H111` a relation or a type
      named as lowering names a constructor's relations
      (`Herbrand.Pass.Constructors`).

    * **Ranges and inline relations** — `H120` a `range` that is not
      alone on one side of `=` in a rule's body (`Herbrand.Check.Types`);
      `H130` an inline relation that is an input or an output, has a
      limit, a lattice or witness column or a preference, or has no
      rule; `H131` an inline relation that reads itself through inline
      relations alone; `H132` an inline relation that a negation or an
      aggregate reads, which reads it as a relation, and a rule of
      which leaves a variable to its reader (a negation of a relation
      whose rules only test their head's variables is read as those
      tests failing, and is not refused). A rule that reads an
      inline relation is checked with the relation's rules written in
      (`Herbrand.Pass.Inline`), and a fault that makes is at the atom
      that reads the relation.

    * **Closed types** — `H150` a string written where a closed type
      is held (`type restart :: one_of("permanent", "transient")`) that
      is none of its members: in an atom, a head, a fact, a term, a
      record, a cast, or compared with a value of the type
      (`Herbrand.Check.Types`); `H151` a closed type that is not a
      subtype of `symbol`, or lists no member, a member that is not a
      string, or one twice.
    * **Demand** (`Herbrand.Check.Demand`) — `H170` a `demand:` that
      names no relation of the scope its relation is declared in;
      `H171` a key that is not the demand relation's: a column the
      relation does not have, more or fewer columns than the demand
      relation has, or a column of another kind of value; `H172` a
      demanded relation that is an input, demands itself or keys a
      lattice or witness column, a demand relation that has such a
      column or a preference, and a demanded member that an instance
      gives a relation; `H173` a rule that cannot be read
      with its guard: one of several heads that take different
      guards, and a component's rule of a demanded relation its
      component does not declare. A rule or a fact of a demanded
      relation is checked with the guard in its body
      (`Herbrand.Pass.Demand`), and a fault in the guard is at the
      rule, with a note that writes the guard.
    * **A program's lints** — `H161` a lint a program names
      (`lints:`) that is no module that can be loaded, or that defines
      neither of a lint's callbacks, and so would check nothing
      (`Herbrand.Program.check/1`).
    * **A project's programs together** — `H160` a relation name two
      rule modules of a project declare, where no program includes
      both for the linker to see (`Herbrand.Program.declared_twice/1`,
      run by `Herbrand.Program.check_project/1` and so by the
      `:herbrand` compiler).
    * **What an instance gives its members** — `H140` a member the
      instance's component does not declare; `H141` a relation given
      to a member that is not declared; `H142` a member and the
      relation it is given of different numbers of columns; `H143` a
      member given a relation that the component derives itself. A
      binding that passes these is the rule it stands for
      (`Herbrand.IR.Init`) and is checked as that rule, at the
      instance.

    * **Names the engine cannot take** (`Herbrand.FlowLog.Names`), asked
      of a program an engine is to host (`interface: true`) — `H060` a
      relation, a column, a type or a variable that FlowLog's text
      cannot spell; `H061` an output named with a Rust keyword, or
      inputs and outputs whose names FlowLog's generated engine cannot
      tell apart; `H062` a relation of two columns named `match` or
      `contains`, whose atoms FlowLog's text reads as its string tests.
      The language reserves no name, and the reference engine solves
      such a program. `H106` an input relation whose
      values reach a constructor with a boolean field: an engine that
      holds a value as an id is given the values' constructors' rows,
      and exchanges rows of strings and numbers (`H023` says the same
      of an output).

  FlowLog checks safety and stratification only for rules an output
  depends on. A fault of those kinds in a rule no output reaches is
  reported as a warning, with the same code. A lattice read in a rule
  no output reaches is not checked: the rule never runs.

  ## What a complete program adds

  One error is not FlowLog's, and is asked for (`complete: true`, which a
  program module's check asks unless the module says otherwise):

    * `H008` — a relation that a rule an output depends on reads, that
      no rule and no fact derives, and that is not an input. FlowLog
      accepts it as a relation with no rows. In a program meant to be
      whole it is a declaration out of step: the relation is another
      program's to derive and is not declared `shared: true`
      (`Herbrand.Rules`), or the rules that derive it were not included.
      `project/1` names the modules of the project that derive one of
      that name.

  ## What is a warning

    * `H050` — a variable used once in a rule;
    * `H051` — a relation that no output depends on and that is not an
      input (across a project's programs, only one that no program
      reads: `project/1`), unless it is declared `library: true`: a
      relation kept for programs outside the project to read. The
      `:herbrand` compiler reports it only for a relation the project's
      own modules declare (`Mix.Tasks.Compile.Herbrand`);
    * `H052` — a rule that derives an input relation, which FlowLog
      accepts, unless the rule says it means to (`derives_input: true`);
    * `H174` — a rule of a demanded relation that writes the
      relation's guard itself, beside other literals;
    * `H110` — a rule of a recursion that builds a union value or a
      list around one the recursion gave it, of types that bound
      neither a list's length (`max:`) nor their values (`bound:`): a
      solve of it may never be done (`Herbrand.Check.Growth`).

  ## Codes that only linking gives

  `link_error/1` turns a `Herbrand.Link.Error` into a diagnostic: `H002`
  an unknown field, `H004` a wide relation read by position, `H005` a
  head or fact that leaves a field out, `H006` modules that are not rule
  modules or include each other in a circle, `H009` a rule module of a
  stale build (compiled against another build of Herbrand than the one
  loaded). The others it gives are the checker's too: `H001`, `H003`,
  `H007`.
  """

  alias Herbrand.Check.Demand
  alias Herbrand.Check.Features
  alias Herbrand.Check.Growth
  alias Herbrand.Check.Interface
  alias Herbrand.Check.Monotone
  alias Herbrand.Check.Normal
  alias Herbrand.Check.Report
  alias Herbrand.Check.Safety
  alias Herbrand.Check.Stratify
  alias Herbrand.Check.TypeDecls
  alias Herbrand.Check.Types
  alias Herbrand.Check.Warnings
  alias Herbrand.Diagnostic
  alias Herbrand.Diagnostic.Span
  alias Herbrand.Elaborate
  alias Herbrand.Elaborated
  alias Herbrand.Graph
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Link.Linked
  alias Herbrand.Pass
  alias Herbrand.Program
  alias Herbrand.Values.Resolve
  alias Herbrand.Values.Schema

  @typedoc """
  What to check beyond the program itself:

    * `:interface` — whether the program must be one an incremental
      engine can host: at least one input and one output,
      every input declared `mutable`, input and output columns of strings
      and numbers, no two outputs written to one file, and no name the
      engine cannot take (`H060`, `H061`, `H062`; default `true`).
    * `:complete` — whether every relation the program reads must be
      derived in it or given to it (`H008`; default `false`, since
      FlowLog accepts a program that is not).
    * `:of` — whose diagnostics to answer: an application, a list of
      them, or a function of a rule module. Only the diagnostics at a
      rule module of those applications (`Application.get_application/1`),
      or one the function answers true for, come back, with every
      diagnostic that has no place. A program that includes a library's
      rule modules is checked whole, and what the check finds in the
      library is the library's to fix: a relation of it that this
      program does not read (`H051`), say. Default: every diagnostic.
  """
  @type option ::
          {:interface, boolean()}
          | {:complete, boolean()}
          | {:of, atom() | [atom()] | (module() -> boolean())}

  @doc """
  A linked program checked: the program elaborated
  (`Herbrand.Elaborated`), with what was found that is no error among
  its `warnings`, or every diagnostic of a program that has an error
  (`diagnostics/2`).

  The elaborated program is the only one the readers after the checker
  take (`Herbrand.Pass.lower/3`, `Herbrand.FlowLog.prepare/2`,
  `Herbrand.Reference.solve/3`), so a program none of them can read is
  refused here, with a code, and nowhere later.

  An error at a rule module `:of` leaves out refuses the program too:
  the diagnostics answered are then those asked for, which may hold no
  error.
  """
  @spec check(Linked.t() | IR.Program.t(), [option()]) ::
          {:ok, Elaborated.t()} | {:error, [Diagnostic.t()]}
  def check(program, opts \\ [])
  def check(%IR.Program{} = program, opts), do: check(Linked.new(program), opts)

  def check(%Linked{} = linked, opts) do
    case checked(linked, opts) do
      {%Elaborated{} = elaborated, diagnostics} ->
        {:ok, %{elaborated | warnings: of(diagnostics, Keyword.get(opts, :of))}}

      {nil, diagnostics} ->
        {:error, of(diagnostics, Keyword.get(opts, :of))}
    end
  end

  @doc """
  Every fault of a linked program, errors and warnings, in the order of
  the files and lines they are at. A bare `Herbrand.IR.Program` is
  checked as one with no record of where it was written, and its
  diagnostics have no spans.

  The program is whole: it holds no include and no named argument
  (`Herbrand.Link` makes such a program from rule modules, and
  `Herbrand.Dl.Parser` from a file).
  """
  @spec diagnostics(Linked.t() | IR.Program.t(), [option()]) :: [Diagnostic.t()]
  def diagnostics(program, opts \\ [])
  def diagnostics(%IR.Program{} = program, opts), do: diagnostics(Linked.new(program), opts)

  def diagnostics(%Linked{} = linked, opts) do
    {_elaborated, diagnostics} = checked(linked, opts)
    of(diagnostics, Keyword.get(opts, :of))
  end

  # The program elaborated, where nothing found is an error, and every
  # diagnostic.
  defp checked(%Linked{program: program, origins: origins} = linked, opts) do
    ctx = %{
      program: program,
      origins: origins,
      interface?: Keyword.get(opts, :interface, true),
      complete?: Keyword.get(opts, :complete, false)
    }

    whole!(program.statements)

    {flat, diagnostics} =
      try do
        flat = Program.instantiate(program)
        {flat, flat(flat, ctx)}
      rescue
        error in Program.Error -> {nil, [structure(error, ctx)]}
      end

    {elaborated, diagnostics} =
      if errors?(diagnostics) do
        {nil, diagnostics}
      else
        case Elaborate.program(program, flat) do
          {:ok, elaborated} ->
            # The declarations are as instantiated here: an elaboration
            # rewrites values in rules, and no name.
            {Elaborated.put_declared(
               %Elaborated{
                 program: elaborated,
                 entry: linked.entry,
                 origins: origins,
                 modules: linked.modules
               },
               flat
             ), diagnostics}

          {:error, faults} ->
            {nil, diagnostics ++ Enum.map(faults, &Report.diagnostic(:error, negated(), &1, ctx))}
        end
      end

    # A component's rule is checked in every instance, and found at fault
    # in each: it is reported once, as an error if it is one anywhere.
    diagnostics =
      diagnostics
      |> Enum.sort_by(&(&1.severity != :error))
      |> Enum.uniq_by(
        &{&1.code, &1.message, &1.span && {&1.span.file, &1.span.line, &1.span.token}}
      )
      |> Enum.sort_by(&{&1.span == nil, &1.span && &1.span.file, &1.span && &1.span.line})

    {elaborated, diagnostics}
  end

  # A component's rule that negates a float in one instance and a whole
  # number in another (`Herbrand.Elaborate`).
  defp negated do
    %{
      code: "H016",
      message:
        "a value is negated as a float in one instance of its component and as a whole " <>
          "number in another",
      at: {[], nil},
      notes: [
        "`-x` is `0.0 - x` of a float and `0 - x` of a whole number, and a component's " <>
          "rule is one text in every instance"
      ],
      help: "write the zero out: `0.0 - x` or `0 - x`"
    }
  end

  # The diagnostics at the rule modules asked for (`:of`), and those at
  # no module.
  defp of(diagnostics, nil), do: diagnostics

  defp of(diagnostics, own?) when is_function(own?, 1) do
    Enum.filter(diagnostics, fn
      %Diagnostic{span: %Span{module: module}} when module != nil -> own?.(module)
      _placeless -> true
    end)
  end

  defp of(diagnostics, applications) when is_atom(applications) or is_list(applications) do
    applications = List.wrap(applications)
    of(diagnostics, &(Application.get_application(&1) in applications))
  end

  @doc """
  What each program's check found, read as one project's: `checked`
  holds, for each program, the rule modules it was linked from and its
  diagnostics (`check/2`), and each program's diagnostics come back
  without the `H051` warnings that are true of that program alone.

  A module several programs include is a library to each: a program
  that reads half of its relations leaves the other half unreached, and
  `check/2`, which sees one program, warns of each. Here a relation is
  unreached only when every program that was linked from its module
  says so. One that some program reads is that program's, and is
  reported in none.

  A relation a program reads that nothing in it derives (`H008`) is
  often derived by rules of the project that the program does not
  include. Each such diagnostic comes back with a note naming the rule
  modules, of any program, whose rules or facts derive a relation of
  that name.
  """
  @spec project(%{program => {[module()], [Diagnostic.t()]}}) :: %{program => [Diagnostic.t()]}
        when program: term()
  def project(checked) when is_map(checked) do
    # Every program by the modules it was linked from, and every place a
    # program finds an unreached relation at.
    includers =
      for {program, {modules, _diagnostics}} <- checked, module <- modules, reduce: %{} do
        acc -> Map.update(acc, module, [program], &[program | &1])
      end

    unreached =
      for {program, {_modules, diagnostics}} <- checked,
          %Diagnostic{code: "H051", span: %Span{}} = diagnostic <- diagnostics,
          into: MapSet.new(),
          do: {program, unreached_at(diagnostic)}

    underived? =
      Enum.any?(checked, fn {_program, {_modules, diagnostics}} ->
        Enum.any?(diagnostics, &match?(%Diagnostic{code: "H008"}, &1))
      end)

    derivers = if underived?, do: derivers(Map.keys(includers)), else: %{}

    Map.new(checked, fn {program, {_modules, diagnostics}} ->
      {program,
       diagnostics
       |> Enum.filter(fn
         %Diagnostic{code: "H051", span: %Span{module: module}} = diagnostic ->
           at = unreached_at(diagnostic)

           includers
           |> Map.get(module, [program])
           |> Enum.all?(&MapSet.member?(unreached, {&1, at}))

         _other ->
           true
       end)
       |> Enum.map(&derived_elsewhere(&1, derivers))}
    end)
  end

  # The rule modules whose rules or facts derive each relation, by the
  # relation's name in lower case, as the modules spell their heads.
  defp derivers(modules) do
    for module <- Enum.sort(modules),
        Herbrand.Rules.rules?(module),
        name <- module.__herbrand__(:ir).statements |> Enum.flat_map(&heads/1) |> Enum.uniq(),
        reduce: %{} do
      acc -> Map.update(acc, Herbrand.Name.key(name), [module], &(&1 ++ [module]))
    end
  end

  defp heads(%IR.Rule{heads: heads}), do: Enum.map(heads, & &1.relation)
  defp heads(%IR.Fact{relation: relation}), do: [relation]
  defp heads(%IR.Component{body: body}), do: Enum.flat_map(body, &heads/1)
  defp heads(_other), do: []

  defp derived_elsewhere(
         %Diagnostic{code: "H008", span: %Span{token: name}} = diagnostic,
         derivers
       )
       when is_binary(name) do
    case Map.get(derivers, Herbrand.Name.key(name), []) do
      [] ->
        diagnostic

      modules ->
        listed = Enum.map_join(modules, ", ", &"`#{inspect(&1)}`")

        note =
          "in this project, #{listed} #{if length(modules) == 1, do: "derives", else: "derive"} " <>
            "a relation of this name"

        %{diagnostic | notes: diagnostic.notes ++ [note]}
    end
  end

  defp derived_elsewhere(diagnostic, _derivers), do: diagnostic

  defp unreached_at(%Diagnostic{span: %Span{file: file, line: line, token: token}}),
    do: {file, line, token}

  # A unit's atoms may name their arguments, which only linking places.
  defp whole!(statements) do
    Enum.each(statements, fn
      %IR.Component{body: body} ->
        whole!(body)

      %IR.Rule{heads: heads, body: body} ->
        atoms = heads ++ for(%IR.Atom{} = atom <- body, do: atom)
        Enum.each(atoms, &positional!(&1.relation, &1.args))

      %IR.Fact{relation: relation, args: args} ->
        positional!(relation, args)

      _other ->
        :ok
    end)
  end

  defp positional!(_relation, args) when is_list(args), do: :ok

  defp positional!(relation, {:named, _named}) do
    raise ArgumentError,
          "`#{relation}` names its arguments; a whole program is checked: link it first (`Herbrand.Link`)"
  end

  @doc "Whether any of the diagnostics is an error."
  @spec errors?([Diagnostic.t()]) :: boolean()
  def errors?(diagnostics), do: Enum.any?(diagnostics, &Diagnostic.error?/1)

  # ---------------------------------------------------------------------------
  # The flat program, stage by stage
  # ---------------------------------------------------------------------------

  defp flat(flat, ctx) do
    {types, type_faults} = TypeDecls.types(flat.types, ctx)
    {relations, broken, relation_faults} = relations(flat.relations, types, ctx)
    {flat, ambiguous} = resolved(flat, ctx)
    {flat, binding_faults} = bindings(flat, relations, ctx)
    # A fault of the rule a binding stands for says which binding.
    ctx = Map.put(ctx, :bindings, Map.new(flat.bindings, &{{&1.id, &1.via}, &1}))

    env = %{
      relations: relations,
      tuples: types.tuples,
      parents: types.parents,
      members: types.members,
      sealed: types.sealed,
      names: types.names,
      constructors: types.constructors,
      lists: types.lists
    }

    {io, directive_faults} = directives(flat, relations, ctx)
    demand = Demand.check(flat, relations, io.inputs)
    broken = Enum.reduce(demand.broken, broken, &Map.put(&2, &1, true))
    # A fault in the guard a rule is read with says where the guard is from.
    ctx = Map.put(ctx, :guards, demand.guards)

    demand_faults =
      for {severity, fault, origin} <- demand.faults,
          do: Report.diagnostic(severity, fault, origin, ctx)

    {inline, broken, inline_faults} = inline(flat, relations, io, env, broken, ctx)
    {entries, rule_faults} = rules(flat.rules, env, broken, inline, ctx)
    {facts, fact_faults} = facts(flat.facts, env, broken, ctx)
    facts = Map.drop(facts, Map.keys(inline.gone))
    {entries, facts, fold_faults} = fold(entries, facts, ctx)

    live = live(entries, facts, io)

    state = %{
      entries: entries,
      facts: facts,
      io: io,
      live: live,
      relations: relations,
      values: types,
      inline: inline
    }

    recursions = recursions(state)
    variables = Warnings.variables(flat.rules)

    type_faults ++
      ambiguous ++
      TypeDecls.bounds(flat.types, ctx) ++
      TypeDecls.reserved(flat, types, ctx) ++
      relation_faults ++
      binding_faults ++
      directive_faults ++
      demand_faults ++
      inline_faults ++
      rule_faults ++
      fact_faults ++
      fold_faults ++
      safety(state, ctx) ++
      stratification(recursions, state, ctx) ++
      monotone(recursions, state, ctx) ++
      features(recursions, state, ctx) ++
      Interface.inputs(state, ctx) ++
      Interface.underived(state, ctx) ++
      Interface.interface(state, flat, variables, ctx) ++
      Warnings.singletons(variables, flat.relations, ctx) ++
      growth(recursions, state, flat.types, ctx) ++
      Warnings.unreached(state, flat.relations, ctx) ++
      Warnings.derived_inputs(state, ctx)
  end

  # ---------------------------------------------------------------------------
  # Which union a term is of
  # ---------------------------------------------------------------------------

  # Two unions may each declare a constructor of one name, and a term
  # that names it is of the union its place asks for
  # (`Herbrand.Values.Resolve`). Every check after this one reads the
  # rules and facts with that written into their terms. A term no place
  # gives a union is reported here, once, and read on as the first
  # union's.
  defp resolved(flat, ctx) do
    resolve =
      Herbrand.Typing.context(
        Schema.new(for({decl, _origin} <- flat.types, do: decl)),
        for(relation <- flat.relations, do: {relation.name, relation.fields})
      )

    {rules, rule_faults} = Enum.map_reduce(flat.rules, [], &resolved(&1, &2, resolve, ctx))
    {facts, faults} = Enum.map_reduce(flat.facts, rule_faults, &resolved(&1, &2, resolve, ctx))
    {%{flat | rules: rules, facts: facts}, Enum.reverse(faults)}
  end

  defp resolved({statement, origin}, faults, resolve, ctx) do
    {statement, ambiguities} = Resolve.statement(statement, resolve)

    faults =
      Enum.reduce(ambiguities, faults, fn {name, unions}, faults ->
        fault = %{
          code: "H107",
          message:
            "`:#{name}` is a constructor of #{Enum.map_join(unions, " and of ", &"`#{&1}`")}, " <>
              "and nothing says which this term is of",
          at: {[], ":" <> name},
          notes: [
            "a term is of the union its place asks for: the column it stands in, the field " <>
              "of the term around it, or the other side of its comparison"
          ],
          help: "say which: `as({:#{name}, ...}, #{hd(unions)})`"
        }

        [Report.diagnostic(:error, fault, origin, ctx) | faults]
      end)

    {{statement, origin}, faults}
  end

  # ---------------------------------------------------------------------------
  # Relations
  # ---------------------------------------------------------------------------

  # Each relation by its key with its columns' types, the keys of those
  # whose types do not resolve (rules over them are not checked), and
  # what is wrong with the declarations.
  defp relations(declared, types, ctx) do
    init = {%{}, %{}, []}

    {relations, broken, faults} =
      Enum.reduce(declared, init, fn relation, {relations, broken, faults} ->
        origin = %{id: relation.id, via: relation.via}
        key = relation.key

        case relations do
          %{^key => first} ->
            fault = %{
              code: "H010",
              message: "relation `#{relation.name}` is declared twice",
              at: {[], relation.name},
              label: "declared again here",
              labels: [{{first.origin, [], first.name}, "first declared here"}],
              notes: ["relations are named without regard to case"]
            }

            {relations, broken, [Report.diagnostic(:error, fault, origin, ctx) | faults]}

          _first ->
            {columns, column_faults} = columns(relation, types)

            entry = %{
              name: relation.name,
              columns: columns,
              mode: relation.mode,
              prefer: relation.prefer,
              origin: origin
            }

            broken = if column_faults == [], do: broken, else: Map.put(broken, relation.key, true)

            valued = valued(relation, columns)
            said = for %{at: {[], column}} <- valued, do: column

            ordered =
              Enum.reject(lattice(relation, columns) ++ Features.declaration(entry), fn fault ->
                fault.code in ["H020", "H080"] and elem(fault.at, 1) in said
              end)

            found =
              Enum.map(
                column_faults ++ valued ++ ordered,
                &Report.diagnostic(:error, &1, origin, ctx)
              )

            {Map.put(relations, relation.key, entry), broken, Enum.reverse(found, faults)}
        end
      end)

    {relations, broken, Enum.reverse(faults)}
  end

  defp columns(relation, types) do
    {columns, faults} =
      Enum.map_reduce(relation.fields, [], fn %IR.Field{name: name, type: type}, faults ->
        lattice = if match?({op, _} when op in [:min, :max], type), do: elem(type, 0)
        witness = match?({:witness, _}, type)

        case TypeDecls.resolve(type, types) do
          {:ok, resolved} ->
            {%{
               name: name,
               data: resolved.data,
               tid: resolved.tid,
               lattice: lattice,
               witness: witness
             }, faults}

          {:error, unknown} ->
            fault =
              TypeDecls.field_type(
                unknown,
                "`#{relation.name}.#{name}`",
                "#{relation.name}.#{name}",
                types
              )

            {%{name: name, data: :symbol, tid: :symbol, lattice: lattice, witness: witness},
             [fault | faults]}
        end
      end)

    {columns, Enum.reverse(faults)}
  end

  # A union value or a list has no order to keep the least or greatest
  # by, as a lattice value or as a witness.
  defp valued(relation, columns) do
    for column <- columns, column.lattice != nil or column.witness, Types.value?(column.data) do
      how = if column.witness, do: "a witness", else: "a lattice"

      %{
        code: "H103",
        message:
          "`#{relation.name}.#{column.name}` is #{how} column of `#{Types.name(column.data)}`, " <>
            "which has no order",
        at: {[], column.name},
        notes: ["union values and lists compare with `=` and `!=` only"]
      }
    end
  end

  defp lattice(relation, columns) do
    case Enum.filter(columns, & &1.lattice) do
      [] ->
        []

      [column] ->
        if Types.numeric?(column.data) or column.data == :symbol do
          []
        else
          [
            %{
              code: "H020",
              message:
                "`#{relation.name}.#{column.name}` keeps the #{extreme(column.lattice)} `#{Types.name(column.data)}`, which has no order",
              at: {[], column.name},
              notes: ["a lattice column is over numbers or strings"]
            }
          ]
        end

      [_first, second | _] ->
        [
          %{
            code: "H020",
            message: "relation `#{relation.name}` has more than one lattice column",
            at: {[], second.name},
            notes: ["a lattice keeps one value for each combination of the other columns"]
          }
        ]
    end
  end

  defp extreme(:min), do: "least"
  defp extreme(:max), do: "greatest"

  # ---------------------------------------------------------------------------
  # Directives
  # ---------------------------------------------------------------------------

  defp directives(flat, relations, ctx) do
    {inputs, input_faults} = directive(flat.inputs, "input", relations, ctx)
    {outputs, output_faults} = directive(flat.outputs, "output", relations, ctx)
    {limits, limit_faults} = directive(flat.limits, "limit", relations, ctx)

    tuple_faults =
      for {key, {_input, origin}} <- inputs,
          %{name: name, columns: columns} = Map.fetch!(relations, key),
          column = Enum.find(columns, &match?({:tuple, _}, &1.data)) do
        fault = %{
          code: "H021",
          message: "input relation `#{name}` has a tuple column, `#{column.name}`",
          at: {[], name},
          notes: ["rules build tuples; an input's rows are strings and numbers"]
        }

        Report.diagnostic(:error, fault, origin, ctx)
      end

    none =
      if flat.outputs == [] do
        [
          %Diagnostic{
            severity: :error,
            code: "H023",
            message: "the program has no output, so nothing it derives could be read",
            help: "mark a relation with `output name`"
          }
        ]
      else
        []
      end

    io = %{inputs: inputs, outputs: outputs, limits: limits}
    {io, input_faults ++ output_faults ++ limit_faults ++ tuple_faults ++ none}
  end

  # One kind of directive: each by its relation's key, and those naming
  # no relation or naming one twice.
  defp directive(entries, kind, relations, ctx) do
    {found, faults} =
      Enum.reduce(entries, {%{}, []}, fn {%{relation: name} = statement, origin},
                                         {found, faults} ->
        key = Herbrand.Name.key(name)

        cond do
          not is_map_key(relations, key) ->
            fault = unknown_relation(name, relations, "this #{kind} names")
            {found, [Report.diagnostic(:error, fault, origin, ctx) | faults]}

          is_map_key(found, key) ->
            {_first, first_origin} = Map.fetch!(found, key)

            fault = %{
              code: "H022",
              message: "relation `#{name}` is given two `#{kind}` directives",
              at: {[], name},
              labels: [{{first_origin, [], name}, "the first is here"}]
            }

            {found, [Report.diagnostic(:error, fault, origin, ctx) | faults]}

          true ->
            {Map.put(found, key, {statement, origin}), faults}
        end
      end)

    {found, Enum.reverse(faults)}
  end

  defp unknown_relation(name, relations, reader, path \\ []) do
    %{
      code: "H001",
      message: "no relation is named `#{name}`",
      at: {path, name},
      label: "#{reader} `#{name}`",
      help: Types.nearest(name, for({_key, %{name: declared}} <- relations, do: declared))
    }
  end

  # ---------------------------------------------------------------------------
  # Inline relations
  # ---------------------------------------------------------------------------

  # What the program's inline relations are, for the rules that read
  # them:
  #
  #   * `env` — those that can be written into their readers
  #     (`Herbrand.Pass.Inline.env/1`): declared soundly, in no cycle,
  #     and with rules that check;
  #   * `gone` — the keys of those nothing reads as a relation, whose
  #     rules are no rules of the lowered program;
  #   * `kept` — the keys of those a negation or an aggregate reads,
  #     which are relations of the lowered program;
  #   * `read` — the keys of those some rule reads at all.
  #
  # An inline relation at fault is added to `broken`, so that a rule
  # that reads it is not checked against it.
  defp inline(flat, relations, io, env, broken, ctx) do
    declared =
      for %{inline: true} = relation <- flat.relations, into: %{}, do: {relation.key, relation}

    if map_size(declared) == 0 do
      {%{env: nil, gone: %{}, kept: %{}, read: %{}}, broken, []}
    else
      statements =
        for(
          r <- flat.relations,
          do: %IR.Relation{name: r.name, fields: r.fields, inline: r.inline}
        ) ++
          for({rule, _origin} <- flat.rules, do: rule) ++
          for({fact, _origin} <- flat.facts, do: fact)

      all = Pass.Inline.env(statements)

      faults =
        inline_declarations(declared, all, relations, io, flat, ctx) ++
          inline_cycles(all, relations, ctx)

      at_fault = for {key, _diagnostic} <- faults, into: %{}, do: {key, true}
      broken = Map.merge(broken, at_fault)
      sound = Map.drop(all, Map.keys(at_fault))
      gone = for {key, %{kept?: false}} <- all, into: %{}, do: {key, true}

      # The rules of an inline relation are checked once, where they are
      # written, with the inline relations they read as plain atoms. One
      # at fault is not written into its readers.
      {wrong, rule_faults} = inline_rules(flat.rules, sound, gone, env, broken, ctx)
      broken = Map.merge(broken, wrong)

      read =
        for {%IR.Rule{body: body}, _origin} <- flat.rules,
            {_how, name} <- IR.body_references(body),
            key = Herbrand.Name.key(name),
            is_map_key(all, key),
            into: %{},
            do: {key, true}

      inline = %{
        env: Map.drop(sound, Map.keys(wrong)),
        gone: gone,
        kept: for({key, %{kept?: true}} <- all, into: %{}, do: {key, true}),
        read: read
      }

      {inline, broken, Enum.map(faults, &elem(&1, 1)) ++ rule_faults}
    end
  end

  # What an inline relation cannot be: it has no rows of its own to be
  # given, written, limited or chosen among (`H130`).
  defp inline_declarations(declared, all, relations, io, flat, ctx) do
    later =
      for {%IR.Rule{heads: heads, tier: tier, derives_input: extends?}, _origin} <- flat.rules,
          tier != 0 or extends?,
          %IR.Atom{relation: name} <- heads,
          into: %{} do
        how = if tier != 0, do: "a rule in tier #{tier}", else: "a rule that extends an input"
        {Herbrand.Name.key(name), how}
      end

    for {key, relation} <- Enum.sort(declared),
        %{columns: columns} = entry <- [Map.get(relations, key)],
        why <-
          [
            is_map_key(io.inputs, key) && "is an input",
            is_map_key(io.outputs, key) && "is an output",
            is_map_key(io.limits, key) && "has a limit",
            relation.mode != nil && "is declared `#{relation.mode}`",
            relation.shared && "is shared",
            relation.prefer != nil && "has a preference",
            Enum.any?(columns, & &1.lattice) && "has a lattice column",
            Enum.any?(columns, & &1.witness) && "has a witness column",
            later[key] && "has #{later[key]}",
            all[key].rules == [] && "has no rule"
          ]
          |> Enum.filter(& &1)
          |> Enum.take(1) do
      fault = %{
        code: "H130",
        message: "the inline relation `#{entry.name}` #{why}",
        at: {[], entry.name},
        notes: [
          "an inline relation is never computed: a rule that reads it reads its rules " <>
            "written in its place, so it has no rows to give, write, limit or choose " <>
            "among, and without rules it is nothing"
        ],
        help: "drop `inline: true`, and the relation is computed as any other"
      }

      {key, Report.diagnostic(:error, fault, entry.origin, ctx)}
    end
  end

  # An inline relation that reads itself, through inline relations
  # alone, would be written into itself for ever (`H131`).
  defp inline_cycles(all, relations, ctx) do
    reads = Pass.Inline.reads(all)

    for {key, _rules} <- Enum.sort(all),
        through = inline_cycle(reads[key], reads, key, [key]),
        %{} = entry <- [Map.get(relations, key)] do
      names = Enum.map_join(through, ", which reads ", &"`#{Map.fetch!(relations, &1).name}`")

      fault = %{
        code: "H131",
        message: "the inline relation `#{entry.name}` reads itself",
        at: {[], entry.name},
        notes: [
          "it reads #{names}",
          "a rule that reads an inline relation reads its rules written in its place, and " <>
            "the rules of this one would be written into themselves without end"
        ],
        help: "a recursive relation is computed: drop `inline: true` from one in the cycle"
      }

      {key, Report.diagnostic(:error, fault, entry.origin, ctx)}
    end
  end

  # ---------------------------------------------------------------------------
  # What an instance gives its members
  # ---------------------------------------------------------------------------

  # A binding of an instance is the rule it stands for
  # (`Herbrand.IR.Init`), and that rule is checked as any other, at the
  # instance. What is wrong with the binding itself is said of the
  # binding: a member the component does not declare, a relation that
  # is not declared, the two of different widths, and a member the
  # component derives itself. The rule of a binding at fault in one of
  # the first three ways is not checked: it would say the same again as
  # a fault of a rule nobody wrote.
  defp bindings(%{bindings: []} = flat, _relations, _ctx), do: {flat, []}

  defp bindings(flat, relations, ctx) do
    derived = derived_inside(flat)

    {skipped, faults} =
      Enum.reduce(flat.bindings, {MapSet.new(), []}, fn binding, {skipped, faults} ->
        origin = %{id: binding.id, via: binding.via}

        case binding_fault(binding, relations, derived) do
          nil ->
            {skipped, faults}

          %{code: "H143"} = fault ->
            {skipped, [Report.diagnostic(:error, fault, origin, ctx) | faults]}

          fault ->
            {MapSet.put(skipped, origin),
             [Report.diagnostic(:error, fault, origin, ctx) | faults]}
        end
      end)

    rules = Enum.reject(flat.rules, fn {_rule, origin} -> MapSet.member?(skipped, origin) end)
    {%{flat | rules: rules}, Enum.reverse(faults)}
  end

  defp binding_fault(binding, relations, derived) do
    %{instance: instance, component: component, member: member, relation: relation} = binding
    bound = relations[Herbrand.Name.key(binding.bound)]
    to = relations[Herbrand.Name.key(binding.to)]

    cond do
      bound == nil ->
        prefix = Herbrand.Name.key(String.replace_suffix(binding.bound, member, ""))

        members =
          for {key, %{name: name}} <- relations,
              String.starts_with?(key, prefix),
              local = String.slice(name, String.length(prefix)..-1//1),
              not String.contains?(local, "."),
              do: local

        %{
          code: "H140",
          message: "the component `#{component}` declares no relation `#{member}`",
          at: {[], member},
          label: "the instance `#{instance}` gives `#{member}` a relation",
          help: Types.nearest(member, members)
        }

      to == nil ->
        %{
          code: "H141",
          message: "no relation is named `#{relation}`",
          at: {[], relation},
          label: "the instance `#{instance}` gives its `#{member}` this relation",
          help: Types.nearest(relation, for({_key, %{name: declared}} <- relations, do: declared))
        }

      length(bound.columns) != length(to.columns) ->
        %{
          code: "H142",
          message:
            "`#{member}` of the component `#{component}` has #{width(length(bound.columns))} " <>
              "and `#{relation}` has #{width(length(to.columns))}",
          at: {[], relation},
          label: "the instance `#{instance}` gives its `#{member}` this relation",
          notes: [
            "a member takes a relation column for column; a rule " <>
              "`#{instance}.#{member}(...)` says which columns it takes otherwise"
          ]
        }

      is_map_key(derived, {Herbrand.Name.key(binding.bound), binding.inside}) ->
        %{
          code: "H143",
          message: "the component `#{component}` derives its `#{member}` itself",
          at: {[], member},
          label: "the instance `#{instance}` gives `#{member}` a relation",
          notes: [
            "an instance gives a relation to a member its component only reads; a rule " <>
              "`#{instance}.#{member}(...)` adds rows to one the component derives"
          ]
        }

      true ->
        nil
    end
  end

  defp width(1), do: "1 column"
  defp width(count), do: "#{count} columns"

  # Each relation a component's own statement derives or reads as an
  # input, with every chain of instances such a statement is made in.
  defp derived_inside(flat) do
    heads =
      for {%IR.Rule{heads: heads}, origin} <- flat.rules,
          %IR.Atom{relation: relation} <- heads,
          do: {relation, origin}

    stated =
      for {%{relation: relation}, origin} <- flat.facts ++ flat.inputs, do: {relation, origin}

    for {relation, %{via: via}} <- heads ++ stated,
        depth <- 1..length(via)//1,
        into: %{},
        do: {{Herbrand.Name.key(relation), Enum.take(via, depth)}, true}
  end

  # The relations on a path from `next` back to `target`, or `nil`.
  defp inline_cycle(next, reads, target, seen) do
    Enum.find_value(next, fn key ->
      cond do
        key == target ->
          [key]

        key in seen ->
          nil

        true ->
          with [_ | _] = path <- inline_cycle(reads[key], reads, target, [key | seen]),
               do: [key | path]
      end
    end)
  end

  # The faults of the rules of inline relations nothing reads as a
  # relation, by structure and by name, and the keys of the relations
  # whose rules have one.
  defp inline_rules(rules, sound, gone, env, broken, ctx) do
    for {rule, origin} <- rules,
        undeclared(rule, env.relations) == [],
        normal <- Normal.expand(rule),
        normal = canonical(normal),
        is_map_key(gone, normal.relation),
        is_map_key(sound, normal.relation),
        not touches?(normal, broken),
        fault <- inline_rule(normal, env),
        reduce: {%{}, []} do
      {wrong, faults} ->
        {Map.put(wrong, normal.relation, true),
         faults ++ [Report.diagnostic(:error, fault, origin, ctx)]}
    end
  end

  defp inline_rule(normal, env) do
    with {:ok, substituted} <- Normal.substitute(normal),
         :ok <- Types.check_rule(substituted, env, head: :given) do
      []
    else
      {:error, {:computed_in_atom, var, path}} ->
        [
          %{
            code: "H035",
            message: "`#{var}` is a computed value, and stands in an atom that only tests",
            at: {path, var}
          }
        ]

      {:error, {:computed_in_term, value, path}} ->
        [
          %{
            code: "H035",
            message: "a term in an atom that only tests has a computed field",
            at: {path, Types.spelled(value) || List.first(Normal.vars(value))}
          }
        ]

      {:error, fault} ->
        [fault]
    end
  end

  # ---------------------------------------------------------------------------
  # Rules and facts: names, rewriting, types
  # ---------------------------------------------------------------------------

  # A rule entry is one rewritten rule: `ok?` when nothing was found
  # wrong with it so far, and so worth the later stages' attention.
  defp rules(rules, env, broken, inline, ctx) do
    {entries, faults} =
      Enum.reduce(rules, {[], []}, fn {rule, origin}, {entries, faults} ->
        case undeclared(rule, env.relations) do
          [] ->
            {more, found} = rewritten(rule, origin, env, broken, inline, ctx)
            found = sealed_casts(rule, origin, env, ctx) ++ found
            {Enum.reverse(more, entries), Enum.reverse(found, faults)}

          unknown ->
            found = Enum.map(unknown, &Report.diagnostic(:error, &1, origin, ctx))
            {entries, Enum.reverse(found, faults)}
        end
      end)

    entries = entries |> Enum.reverse() |> Enum.with_index(fn entry, index -> {index, entry} end)
    {entries, Enum.reverse(faults)}
  end

  # The casts a rule writes to a sealed type its head's relation does not
  # make (`H180`), read where the rule is written: a cast that an inline
  # relation's rule wrote is that rule's, whichever rule reads it.
  defp sealed_casts(_rule, _origin, %{sealed: sealed}, _ctx) when map_size(sealed) == 0, do: []

  defp sealed_casts(rule, origin, env, ctx) do
    rule
    |> Normal.expand()
    |> Enum.flat_map(fn normal ->
      normal = canonical(normal)
      Types.sealed_casts(normal, env) ++ sealed_constants(normal, env)
    end)
    |> Enum.uniq()
    |> Enum.map(&Report.diagnostic(:error, &1, origin, ctx))
  end

  # The constants a rule writes where a sealed type is held and its
  # head's relation does not make (`H180`), read as the casts are: in
  # the rule as written, a variable its own equality gives a constant
  # being that constant. A rule at fault otherwise says nothing here.
  defp sealed_constants(normal, env) do
    case Normal.substitute(normal) do
      {:ok, substituted} -> Types.sealed_constants(substituted, env)
      {:error, _fault} -> []
    end
  end

  defp undeclared(%IR.Rule{heads: heads, body: body}, relations) do
    # An aggregate in a head's argument reads relations too.
    read = IR.body_references(body) ++ IR.head_references(heads)

    heads =
      for {%IR.Atom{relation: name}, index} <- Enum.with_index(heads),
          not is_map_key(relations, Herbrand.Name.key(name)),
          do: unknown_relation(name, relations, "this rule derives", [{:head, index}])

    body =
      for {_how, name} <- read,
          not is_map_key(relations, Herbrand.Name.key(name)),
          uniq: true,
          do: unknown_relation(name, relations, "this rule reads")

    heads ++ body
  end

  # The rules a written rule stands for, each read with the inline
  # relations it reads written in. A rule of an inline relation that
  # nothing reads as a relation is no rule of the program: it was
  # checked where the inline relations were (`inline/6`).
  defp rewritten(rule, origin, env, broken, inline, ctx) do
    extends? = rule.derives_input
    tier = rule.tier

    rule
    |> Normal.expand(inline.env)
    |> Enum.reject(&is_map_key(inline.gone, Herbrand.Name.key(&1.relation)))
    |> Enum.map_reduce([], fn normal, faults ->
      normal = canonical(normal)

      # An inline relation's rule that reads no relation of the program
      # is at fault where it is written, and so is no rule to type where
      # it is written in.
      with false <- touches?(normal, broken) or unknown?(normal, env.relations),
           {:ok, substituted} <- Normal.substitute(normal),
           :ok <- Types.check_rule(substituted, env) do
        {%{rule: substituted, origin: origin, ok?: true, extends?: extends?, tier: tier}, faults}
      else
        true ->
          {%{rule: normal, origin: origin, ok?: false, extends?: extends?, tier: tier}, faults}

        {:error, {:computed_in_atom, var, path}} ->
          fault = %{
            code: "H035",
            message: "`#{var}` is a computed value, and stands in an atom that only tests",
            at: {path, var},
            notes: [
              "a negated atom and an atom of a count take variables and constants; " <>
                "nothing binds `#{var}` but an equality with an expression"
            ],
            help: "bind `#{var}` with a positive atom, or compare the column after reading it"
          }

          {%{rule: normal, origin: origin, ok?: false, extends?: extends?, tier: tier},
           [Report.diagnostic(:error, fault, origin, ctx) | faults]}

        {:error, {:computed_in_term, value, path}} ->
          token = Types.spelled(value) || List.first(Normal.vars(value))

          fault = %{
            code: "H035",
            message: "a term in an atom that only tests has a computed field",
            at: {path, token},
            notes: [
              "a negated atom and an atom of a count take variables and constants, in a " <>
                "term's fields too"
            ],
            help: "bind the field's value with a positive atom, or compare it after reading it"
          }

          {%{rule: normal, origin: origin, ok?: false, extends?: extends?, tier: tier},
           [Report.diagnostic(:error, fault, origin, ctx) | faults]}

        {:error, fault} ->
          {%{rule: normal, origin: origin, ok?: false, extends?: extends?, tier: tier},
           [Report.diagnostic(:error, fault, origin, ctx) | faults]}
      end
    end)
    |> then(fn {entries, faults} -> {entries, Enum.reverse(faults)} end)
  end

  # Relations are matched without regard to case: a rewritten rule names
  # each by its key.
  defp canonical(%{relation: relation, body: body} = rule),
    do: %{rule | relation: Herbrand.Name.key(relation), body: canonical_body(body)}

  defp canonical_body(body) do
    Enum.map(body, fn
      {:atom, sign, relation, args, path} ->
        {:atom, sign, Herbrand.Name.key(relation), args, path}

      {:aggregate, var, op, target, inner, path} ->
        {:aggregate, var, op, target, canonical_body(inner), path}

      compare ->
        compare
    end)
  end

  defp touches?(%{relation: relation, body: body}, broken) do
    map_size(broken) > 0 and
      (is_map_key(broken, relation) or Enum.any?(read(body), &is_map_key(broken, &1)))
  end

  defp unknown?(%{body: body}, relations),
    do: Enum.any?(read(body), &(not is_map_key(relations, &1)))

  # Every relation a rewritten body reads, an aggregate's included.
  defp read(body) do
    Enum.flat_map(body, fn
      {:atom, _sign, relation, _args, _path} -> [relation]
      {:aggregate, _var, _op, _target, inner, _path} -> read(inner)
      {:compare, _op, _left, _right, _path} -> []
    end)
  end

  # The keys of the relations facts are stated of, and the facts' faults.
  defp facts(facts, env, broken, ctx) do
    Enum.reduce(facts, {%{}, []}, fn {%IR.Fact{relation: name} = fact, origin}, {keys, faults} ->
      key = Herbrand.Name.key(name)

      cond do
        not is_map_key(env.relations, key) ->
          fault = unknown_relation(name, env.relations, "this fact is of")
          {keys, [Report.diagnostic(:error, fault, origin, ctx) | faults]}

        is_map_key(broken, key) ->
          {Map.put(keys, key, true), faults}

        true ->
          case Types.check_fact(fact, env) do
            :ok ->
              {Map.put(keys, key, true), faults}

            {:error, fault} ->
              {Map.put(keys, key, true), [Report.diagnostic(:error, fault, origin, ctx) | faults]}
          end
      end
    end)
    |> then(fn {keys, faults} -> {keys, Enum.reverse(faults)} end)
  end

  # ---------------------------------------------------------------------------
  # Constants, and what an output depends on
  # ---------------------------------------------------------------------------

  # Rules with their constants evaluated: one that a false comparison
  # makes impossible is gone, and one with nothing left to test is a fact.
  defp fold(entries, facts, ctx) do
    {entries, {facts, faults}} =
      Enum.flat_map_reduce(entries, {facts, []}, fn
        {_index, %{ok?: false}} = entry, acc ->
          {[entry], acc}

        {index, %{rule: rule, origin: origin} = entry}, {facts, faults} ->
          case Normal.fold(rule) do
            {:keep, rule} ->
              {[{index, %{entry | rule: rule}}], {facts, faults}}

            :drop ->
              {[], {facts, faults}}

            :fact ->
              {[], {Map.put(facts, rule.relation, true), faults}}

            :no_rows ->
              fault = Safety.no_rows(rule.head)
              {[], {facts, [Report.diagnostic(:error, fault, origin, ctx) | faults]}}
          end
      end)

    {entries, facts, Enum.reverse(faults)}
  end

  # What FlowLog keeps: the outputs something feeds, the rules that
  # derive a kept relation, and every relation a kept rule reads.
  defp live(entries, facts, io) do
    deriving =
      Enum.reduce(entries, %{}, fn {index, %{rule: rule}}, acc ->
        Map.update(acc, rule.relation, [index], &[index | &1])
      end)

    reads = for {index, %{rule: rule}} <- entries, into: %{}, do: {index, read(rule.body)}

    seeds =
      for {key, _output} <- io.outputs,
          is_map_key(deriving, key) or is_map_key(facts, key) or is_map_key(io.inputs, key),
          do: key

    # One graph of both: a relation reads the rules that derive it, and
    # a rule the relations of its body.
    edges =
      for {relation, indexes} <- deriving,
          into: Map.new(reads, fn {index, read} -> {{:rule, index}, read} end),
          do: {relation, Enum.map(indexes, &{:rule, &1})}

    reached = Graph.reachable(seeds, edges)
    rules = for {{:rule, index}, true} <- reached, into: %{}, do: {index, true}

    relations =
      for {relation, true} <- reached, is_binary(relation), into: %{}, do: {relation, true}

    %{rules: rules, relations: relations, deriving: deriving}
  end

  # ---------------------------------------------------------------------------
  # Safety and stratification
  # ---------------------------------------------------------------------------

  @dead_note "no output depends on this rule, so FlowLog does not check it and never runs it"

  defp safety(state, ctx) do
    for {index, %{rule: rule, origin: origin, ok?: true}} <- state.entries,
        fault = Safety.check(rule) do
      fault = alone(fault, rule, state)

      if is_map_key(state.live.rules, index) do
        Report.diagnostic(:error, fault, origin, ctx)
      else
        fault = Map.update(fault, :notes, [@dead_note], &(&1 ++ [@dead_note]))
        Report.diagnostic(:warning, fault, origin, ctx)
      end
    end
  end

  # An inline relation that a negation or an aggregate reads is read as
  # a relation, so a rule of it that leaves a variable to its reader is
  # at fault where any other rule would be, and says why (`H132`).
  defp alone(%{code: code} = fault, rule, state) when code in ~w[H030 H031 H032 H033] do
    if is_map_key(state.inline.kept, rule.relation) do
      name = Map.fetch!(state.relations, rule.relation).name

      notes = [
        "`#{name}` is read by a negation or an aggregate, which reads an inline relation " <>
          "as a relation of its own: each of its rules binds every variable itself",
        "only a negation of an inline relation of tests is read without computing it: " <>
          "every rule of the relation only compares and matches its head's variables " <>
          "(no atom, no aggregate), and the negated atom gives every column a value (no `_`)"
      ]

      fault
      |> Map.put(:code, "H132")
      |> Map.put(
        :message,
        "a rule of the inline relation `#{name}` does not stand alone: " <> fault.message
      )
      |> Map.update(:notes, notes, &(notes ++ &1))
    else
      fault
    end
  end

  defp alone(fault, _rule, _state), do: fault

  # The rules FlowLog keeps, with the recursions they are in. Only rules
  # found sound so far have a place in a recursion worth reading.
  defp recursions(state) do
    live =
      for {index, %{rule: rule}} <- state.entries,
          is_map_key(state.live.rules, index),
          do: {index, rule}

    {live, Stratify.graph(live)}
  end

  defp monotone({live, graph}, state, ctx) do
    lattices =
      for {key, %{columns: columns}} <- state.relations,
          at = Enum.find_index(columns, & &1.lattice),
          into: %{},
          do: {key, {at, Enum.at(columns, at).lattice}}

    if map_size(lattices) == 0 do
      []
    else
      entries = Map.new(state.entries)
      names = Map.new(state.relations, fn {key, %{name: name}} -> {key, name} end)
      sound = for {index, _rule} = entry <- live, Map.fetch!(entries, index).ok?, do: entry

      for {index, fault} <- Monotone.check(sound, graph, lattices, names) do
        Report.diagnostic(:error, fault, Map.fetch!(entries, index).origin, ctx)
      end
    end
  end

  # A recursion that builds a value around one it reads, of types that
  # bound nothing (`Herbrand.Check.Growth`): a warning, since a counter
  # the lint does not read may well stop it.
  defp growth(_recursions, %{values: %{own: own}}, _decls, _ctx) when map_size(own) == 0, do: []

  defp growth({live, graph}, state, decls, ctx) do
    entries = Map.new(state.entries)
    sound = for {index, _rule} = entry <- live, Map.fetch!(entries, index).ok?, do: entry

    bounded =
      for {%IR.TypeDecl{name: name, type: type, bound: limit} = decl, _origin} <- decls,
          Schema.declares?(decl),
          limit != nil or match?({:list, _element, max} when max != nil, type),
          do: name

    for {index, fault} <- Growth.check(sound, graph, state.relations, state.values, bounded) do
      Report.diagnostic(:warning, fault, Map.fetch!(entries, index).origin, ctx)
    end
  end

  # What preference and witnesses ask of the rules. A relation's tiers
  # are read off every rule, and its recursions off the rules FlowLog
  # keeps, as stratification is.
  # A preference derived inside a recursion is no fault where what
  # decides it lies below the recursion (`Herbrand.Pass.Decided`), and
  # where it does not the fault says which two rules are in the way.
  defp decided([], _entries, _ctx), do: []

  defp decided(faults, entries, ctx) do
    verdicts =
      try do
        {read, _sources} = Pass.Demand.lower(ctx.program)
        flat = Pass.Instantiate.run!(read)

        {written, _sources} =
          if Pass.Inline.used?(flat), do: Pass.Inline.lower(flat), else: {flat, []}

        Pass.Decided.verdicts(written)
      rescue
        # A program at fault elsewhere is not read further here. A pass
        # says so by name: any other exception is a fault of the pass,
        # and is not to pass for a preference nobody explains.
        _error in [Pass.Error, Program.Error] -> %{}
      end

    Enum.flat_map(faults, fn {index, fault} ->
      case verdicts[Map.fetch!(entries, index).rule.relation] do
        :ok ->
          []

        {:error, {later, earlier, reason}} ->
          notes = [
            "inside a recursion a preference stands only where what decides it lies below " <>
              "the recursion: each earlier rule's body is literals the later rule's body " <>
              "holds too and a condition that reads nothing the recursion derives",
            "of a rule of tier #{later} and one of tier #{earlier}: #{reason}"
          ]

          [{index, %{fault | notes: fault.notes ++ notes}}]

        nil ->
          [{index, fault}]
      end
    end)
  end

  defp features({live, graph}, state, ctx) do
    entries = Map.new(state.entries)
    sound = for {index, _rule} = entry <- live, Map.fetch!(entries, index).ok?, do: entry

    by_rule =
      Features.tiers(state.entries, state.relations, state.io.inputs) ++
        decided(Features.recursive(live, graph, state.relations), entries, ctx) ++
        Features.carried(sound, graph, state.relations)

    inputs =
      for {key, %{name: name, columns: columns, origin: origin}} <- state.relations,
          is_map_key(state.io.inputs, key),
          column = Enum.find(columns, & &1.witness) do
        fault = %{
          code: "H081",
          message: "relation `#{name}` has a witness column, `#{column.name}`, and is an input",
          at: {[], column.name},
          notes: [
            "an input's rows are given, not chosen: a program that reads the relation " <>
              "another solved takes its columns as they are"
          ]
        }

        Report.diagnostic(:error, fault, origin, ctx)
      end

    tiers =
      for {_index, %{rule: rule, tier: tier}} <- state.entries, reduce: %{} do
        acc -> Map.update(acc, rule.relation, [tier], &[tier | &1])
      end

    tiers =
      for {key, _} <- state.facts,
          reduce: tiers,
          do: (acc -> Map.update(acc, key, [0], &[0 | &1]))

    named =
      for {key, fault} <- Features.generated(state.relations, tiers) do
        Report.diagnostic(:error, fault, Map.fetch!(state.relations, key).origin, ctx)
      end

    inputs ++
      named ++
      for {index, fault} <- by_rule do
        Report.diagnostic(:error, fault, Map.fetch!(entries, index).origin, ctx)
      end
  end

  defp stratification({live, graph}, state, ctx) do
    entries = Map.new(state.entries)

    for fault <- Stratify.check(live, graph) do
      %{rule: rule, origin: origin} = Map.fetch!(entries, fault.rule)
      name = fn key -> Map.fetch!(state.relations, key).name end
      read = name.(fault.relation)

      steps =
        for {index, reads} <- fault.chain do
          step = Map.fetch!(entries, index)
          {step, name.(step.rule.relation), name.(reads)}
        end

      [{_first, head, _read} | later] = steps
      how = if fault.kind == :negation, do: "not ", else: "count of "

      circle =
        "`#{head}` → #{how}" <>
          Enum.map_join(steps, " → ", fn {_step, _derived, reads} -> "`#{reads}`" end)

      labels =
        for {step, derived, reads} <- later do
          {{step.origin, step.rule.head, derived}, "`#{derived}` is derived from `#{reads}` here"}
        end

      {code, message, label, note} =
        case fault.kind do
          :negation ->
            {"H040", "`#{read}` is negated inside the recursion that derives it",
             "`#{read}` is still being derived when `#{head}` reads its absence",
             "a negation reads a relation that is complete: negate in a rule after the " <>
               "recursion, or derive `#{read}` without reading `#{head}`"}

          :aggregate ->
            {"H041", "`#{read}` is counted inside the recursion that derives it",
             "`#{read}` is still being derived when `#{head}` counts it",
             "an aggregate reads a relation that is complete; a `min` or `max` column " <>
               "merges values across a recursion"}
        end

      fault = %{
        code: code,
        message: message,
        at: {fault.path, read},
        label: label,
        labels: [{{origin, rule.head, head}, "`#{head}` is derived from `#{read}` here"} | labels],
        notes: ["the recursion: #{circle}", note]
      }

      Report.diagnostic(:error, fault, origin, ctx)
    end
  end

  # ---------------------------------------------------------------------------
  # Faults of the program's structure, and of linking
  # ---------------------------------------------------------------------------

  defp structure(%Program.Error{kind: kind, name: name, message: message, id: id}, ctx) do
    code = if kind in [:unknown_type, :recursive_type], do: "H011", else: "H007"
    fault = %{code: code, message: message, at: {[], name}}

    case id do
      nil -> %Diagnostic{severity: :error, code: code, message: message}
      id -> Report.diagnostic(:error, fault, %{id: id, via: []}, ctx)
    end
  end

  @link_codes %{
    unknown_relation: "H001",
    unknown_field: "H002",
    arity: "H003",
    positional_too_wide: "H004",
    incomplete: "H005",
    not_rules: "H006",
    circular_include: "H006",
    ambiguous_relation: "H007",
    unresolved: "H007",
    stale: "H009"
  }

  @doc """
  The diagnostic of rule modules that did not link, at the module, file
  and line the error names, with the nearest name as help when a
  relation or a field was not found.
  """
  @spec link_error(Link.Error.t()) :: Diagnostic.t()
  def link_error(%Link.Error{kind: kind} = error) do
    token =
      case kind do
        :unknown_field -> error.name <> ":"
        _other -> error.name || error.relation
      end

    %Diagnostic{
      severity: :error,
      code: Map.fetch!(@link_codes, kind),
      message: link_message(error),
      span:
        error.file && error.line &&
          %Span{file: error.file, line: error.line, module: error.module, token: token},
      label: link_label(error),
      help: suggestion(error)
    }
  end

  # The nearest name, where a relation or a field was not found and one
  # is near: `nil` otherwise, and never `false`.
  # FlowLog's words for the string tests, which the surface spells as
  # Elixir spells a question, the text first.
  defp suggestion(%Link.Error{kind: :unknown_relation, name: "match"}),
    do: "a string is tested against a pattern with `matches?(text, pattern)`, the text first"

  defp suggestion(%Link.Error{kind: :unknown_relation, name: "contains"}),
    do: "a string is searched for a part with `contains?(text, part)`, the text first"

  defp suggestion(%Link.Error{kind: kind, name: name, candidates: candidates})
       when kind in [:unknown_field, :unknown_relation] and is_binary(name),
       do: Types.nearest(name, candidates) || nil

  defp suggestion(%Link.Error{}), do: nil

  defp link_message(%Link.Error{kind: :unknown_field, relation: relation, name: field}),
    do: "relation `#{relation}` has no field `#{field}`"

  defp link_message(%Link.Error{kind: :unknown_relation, relation: relation}),
    do: "no relation is named `#{relation}`"

  defp link_message(%Link.Error{detail: detail}) when is_binary(detail), do: detail
  defp link_message(%Link.Error{message: message}), do: message

  defp link_label(%Link.Error{kind: :unknown_field, candidates: fields}),
    do: "its fields are " <> Enum.map_join(fields, ", ", &"`#{&1}`")

  defp link_label(_error), do: nil
end
