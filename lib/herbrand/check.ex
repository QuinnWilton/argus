defmodule Herbrand.Check.Error do
  @moduledoc """
  A program the checker refuses, as an exception: what
  `Herbrand.check!/2` raises.

    * `entry` — the rule module the program was linked from, or `nil`
      for a program built as data;
    * `diagnostics` — every diagnostic the check answered, the errors
      and the warnings beside them, as `Herbrand.check/2` answers them
      in `{:error, diagnostics}`;
    * `message` — the program's name and each error on a line: its
      code, what it says, and where it is.

  A caller that wants the faults drawn against their sources formats
  each with `Herbrand.Diagnostic.format/2`.
  """

  alias Herbrand.Diagnostic

  @enforce_keys [:diagnostics, :message]
  defexception [:entry, :diagnostics, :message]

  @type t :: %__MODULE__{
          entry: module() | nil,
          diagnostics: [Diagnostic.t(), ...],
          message: String.t()
        }

  @doc """
  The exception for a program refused with `diagnostics`, which hold an
  error.
  """
  @spec new(module() | nil, [Diagnostic.t(), ...]) :: t()
  def new(entry, [_ | _] = diagnostics) do
    errors = Enum.filter(diagnostics, &Diagnostic.error?/1)

    if errors == [] do
      raise ArgumentError,
            "a program with no error checks: `Herbrand.Check.Error` is of one refused"
    end

    name = if entry, do: inspect(entry), else: "the program"

    %__MODULE__{
      entry: entry,
      diagnostics: diagnostics,
      message: "#{name} does not check:\n" <> Enum.map_join(errors, "\n", &line/1)
    }
  end

  defp line(%Diagnostic{code: code, message: message, span: nil}), do: "  #{code} #{message}"

  defp line(%Diagnostic{code: code, message: message, span: span}),
    do: "  #{code} #{message} (#{span.file}:#{span.line})"
end

defmodule Herbrand.Check do
  @moduledoc """
  Checks a whole program: what an engine would refuse, found before an
  engine is asked, and said where the rule was written.

  `elaborate/2` is a pure function of a linked program
  (`Herbrand.Link.Linked`): it starts no process and reads no file. It
  instantiates the program's components and checks the flat program, so
  a component's rule is checked once for each instance it is made in,
  against the relations it resolves to there.

  ## What it finds

  Every diagnostic is in one table, `Herbrand.Diagnostic.Codes`, with
  its code, what it says, why, what to write instead, and a program
  that shows it. The table's families follow the stages here:

    * **names and declarations**, and what holds a program's components
      together;
    * **types** (`Herbrand.Check.Types`), with nominal, closed and
      sealed subtypes;
    * **safety** (`Herbrand.Check.Safety`) and **stratification**
      (`Herbrand.Check.Stratify`), on the rules as an engine rewrites
      them (`Herbrand.Check.Normal`), and **monotone lattice reads**
      (`Herbrand.Check.Monotone`), which FlowLog accepts and may never
      finish solving;
    * what each **feature** asks beyond the rules of the program it
      lowers to: preference and witnesses (`Herbrand.Check.Features`),
      inline relations and ranges, demand (`Herbrand.Check.Demand`),
      union values and lists, and what an instance binds its members to.
      A rule that reads an inline relation is checked with the
      relation's rules written in, and a rule of a demanded relation
      with its guard in its body: a fault that makes is at the atom or
      the rule, with a note that writes what was read.

  An engine checks safety and stratification only for rules an output
  depends on. A fault of those kinds in a rule no output reaches is
  reported as a warning, with the same code. A lattice read in a rule
  no output reaches is not checked: the rule never runs.

  ## What is asked for

  Two families are not of every program, and are asked for (`t:option/0`):

    * `interface: true` (the default) — what an incremental engine
      needs of a program it is to host: an input and an output that
      something depends on, rows of strings and numbers at its edge,
      and no name the engine cannot take. The language reserves no
      name, and the reference engine solves a program that fails these.
    * `complete: true` (which a program module's check asks unless the
      module says otherwise) — a relation that is read, that nothing
      derives and that is no input (`:underived`). An engine accepts it
      as a relation with no rows. In a program meant to be whole it is
      a declaration out of step: the relation is another program's to
      derive and is not declared `shared: true` (`Herbrand.Rules`), or
      the rules that derive it were not included. `project/1` names the
      modules of the project that derive one of that name.

  ## What only linking gives

  `link_error/1` turns a `Herbrand.Link.Error` into a diagnostic of the
  same table: rule modules that do not link are told as a checked
  program's faults are.
  """

  alias Herbrand.Check.Bindings
  alias Herbrand.Check.Demand
  alias Herbrand.Check.Features
  alias Herbrand.Check.Growth
  alias Herbrand.Check.Interface
  alias Herbrand.Check.Monotone
  alias Herbrand.Check.Normal
  alias Herbrand.Check.Report
  alias Herbrand.Check.Safety
  alias Herbrand.Check.Stratify
  alias Herbrand.Check.Structure
  alias Herbrand.Check.TypeDecls
  alias Herbrand.Check.Types
  alias Herbrand.Check.Warnings
  alias Herbrand.Diagnostic
  alias Herbrand.Diagnostic.Codes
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
      input and output columns of strings and numbers, no two outputs
      written to one file, and no name the engine cannot take (the
      families "A program an engine hosts" and "Names FlowLog cannot
      take" of `Herbrand.Diagnostic.Codes`; default `true`).
    * `:complete` — whether every relation the program reads must be
      derived in it or given to it (`H0312`; default `false`, since
      FlowLog accepts a program that is not).
    * `:of` — whose diagnostics to answer. A program that includes a
      library's rule modules is checked whole, and what the check finds
      in the library is the library's to fix: a relation of it that
      this program does not read (`H0311`), say. So the default,
      `:own`, answers the diagnostics at the rule modules of the entry
      module's own application (`Application.get_application/1`): for
      an entry that is no application's (a test's, a script's, a
      project's while it compiles), the modules that are none's.
      `:all` answers every diagnostic. An application, a list of them,
      or a function of a rule module answers the diagnostics at those
      applications' modules, or at the modules the function answers
      true for. Every diagnostic that has no place comes back whichever
      is asked, and so does every diagnostic of a program with no entry
      module (one built as data). An error at a module left out still
      refuses the program, and is said in one diagnostic where no error
      is among those asked for (`H1403`).

    * `:relations` — which relations a solve of the program is to
      answer (`t:Herbrand.Elaborated.relations/0`; default `:outputs`,
      the ones it declares). For `:all` or a list of names the program
      elaborated is the one `Herbrand.Elaborated.answering/2` makes:
      the program with each relation asked for declared an output. It
      is checked as that program, since an output is asked more than
      another relation: its rules are held to safety and
      stratification as errors, and for an engine (`interface: true`)
      its columns are ones a file holds and its file and name its own.
      An error found so is of a relation asked for, and says so in a
      note. A name that is no relation of the program raises
      `ArgumentError`, as `answering/2` does.

  Any other option raises `ArgumentError`, naming it.
  """
  @type option ::
          {:interface, boolean()}
          | {:complete, boolean()}
          | {:of, :own | :all | atom() | [atom()] | (module() -> boolean())}
          | {:relations, Elaborated.relations()}

  @doc """
  A linked program checked: the program elaborated
  (`Herbrand.Elaborated`), with what was found that is no error among
  its `warnings`, or every diagnostic of a program that has an error
  (`diagnostics/2`).

  The elaborated program is the only one the readers after the checker
  read (`Herbrand.Pass.lower/2`, `Herbrand.FlowLog.prepare/1`,
  `Herbrand.Reference.solve/3`), so a program none of them can read is
  refused here, with a code, and nowhere later.

  An error at a rule module `:of` leaves out refuses the program too:
  the diagnostics answered are then those asked for and, where none of
  them is an error, one more that says where the errors are (`H1403`).

  `Herbrand.check/2` is this for a caller, and takes a rule module or a
  program module too.
  """
  @spec elaborate(Linked.t() | IR.Program.t(), [option()]) ::
          {:ok, Elaborated.t()} | {:error, [Diagnostic.t()]}
  def elaborate(program, opts \\ [])
  def elaborate(%IR.Program{} = program, opts), do: elaborate(Linked.new(program), opts)

  def elaborate(%Linked{} = linked, opts) do
    case checked(linked, opts) do
      {%Elaborated{} = elaborated, diagnostics} ->
        {:ok, %{elaborated | warnings: of(diagnostics, linked, opts)}}

      {nil, diagnostics} ->
        {:error, of(diagnostics, linked, opts)}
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
    of(diagnostics, linked, opts)
  end

  # An option nobody reads changes nothing, and its writer goes on
  # believing it does: `complet: true` would check a program as one that
  # need not be complete.
  @options [:interface, :complete, :of, :relations]

  defp options!(opts) do
    unless Keyword.keyword?(opts) do
      raise ArgumentError, "a check takes its options as a keyword list, not #{inspect(opts)}"
    end

    case Enum.uniq(Keyword.keys(opts)) -- @options do
      [] ->
        :ok

      unknown ->
        raise ArgumentError,
              "a check takes no option " <>
                Enum.map_join(unknown, ", ", &"`#{inspect(&1)}`") <>
                ": its options are " <> Enum.map_join(@options, ", ", &"`#{inspect(&1)}`")
    end
  end

  # The program elaborated, where nothing found is an error, and every
  # diagnostic: of the program as written, and then, where relations
  # are asked for, of the program that declares them outputs.
  defp checked(%Linked{} = linked, opts) do
    options!(opts)
    {relations, opts} = Keyword.pop(opts, :relations, :outputs)

    case written(linked, opts) do
      {%Elaborated{} = elaborated, diagnostics} = checked ->
        case Elaborated.answering(elaborated, relations) do
          ^elaborated ->
            checked

          # The checker read the program before those outputs were in
          # it, and has asked of none of them what it asks of an
          # output. The elaborated program is one it accepts as it
          # stands, so what it refuses now is a relation asked for.
          asking ->
            case written(Elaborated.linked(asking), opts) do
              {%Elaborated{}, _again} -> {asking, diagnostics}
              {nil, found} -> {nil, Enum.map(found, &asked_for/1)}
            end
        end

      refused ->
        refused
    end
  end

  defp asked_for(%Diagnostic{severity: :error, notes: notes} = diagnostic) do
    note =
      "the program declares no such output: the relation is asked for (`relations:`), and " <>
        "the program is checked as one that declares it an output"

    %{diagnostic | notes: notes ++ [note]}
  end

  defp asked_for(%Diagnostic{} = warning), do: warning

  defp written(%Linked{program: program, origins: origins} = linked, opts) do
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
        {flat, flat |> Pass.Demand.read() |> flat(Map.put(ctx, :flat, flat))}
      rescue
        error in Program.Error -> {nil, [Structure.diagnostic(error, ctx)]}
      end

    # What the readers after the checker take: the program with its
    # instances made, and what follows from its types written in.
    elaborated =
      if not errors?(diagnostics) do
        elaborated = Elaborated.new(linked, flat)
        %{elaborated | program: Elaborate.program(elaborated.program)}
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

  # The diagnostics at the rule modules asked for (`:of`), and those at
  # no module. Where every error is at a module left out, the answer
  # would hold none for a program that is refused: one diagnostic says
  # so, with the modules the errors are at.
  defp of(diagnostics, %Linked{entry: entry}, opts) do
    case Keyword.get(opts, :of, :own) do
      :all -> diagnostics
      # A program with no entry module has no module of its own to tell
      # from a library's.
      :own when entry == nil -> diagnostics
      :own -> at(diagnostics, own(entry))
      own? when is_function(own?, 1) -> at(diagnostics, own?)
      applications -> at(diagnostics, among(List.wrap(applications)))
    end
  end

  # The entry's own modules: its application's, and for an entry of no
  # application the modules of none. A project's modules are no
  # application's while it compiles and in its tests' own files, and a
  # dependency's always are.
  defp own(entry) do
    application = Application.get_application(entry)
    &(Application.get_application(&1) == application)
  end

  defp among(applications) do
    if not Enum.all?(applications, &is_atom/1) do
      raise ArgumentError,
            "`of:` takes `:own`, `:all`, an application, a list of applications or a " <>
              "function of a rule module, not `#{inspect(applications)}`"
    end

    &(Application.get_application(&1) in applications)
  end

  defp at(diagnostics, own?) do
    {asked, elsewhere} =
      Enum.split_with(diagnostics, fn
        %Diagnostic{span: %Span{module: module}} when module != nil -> own?.(module)
        _placeless -> true
      end)

    errors = Enum.filter(elsewhere, &Diagnostic.error?/1)
    if errors == [] or errors?(asked), do: asked, else: asked ++ [elsewhere(errors)]
  end

  defp elsewhere(errors) do
    modules = errors |> Enum.map(& &1.span.module) |> Enum.uniq() |> Enum.sort()
    codes = errors |> Enum.map(& &1.code) |> Enum.uniq() |> Enum.sort()

    %Diagnostic{
      severity: :error,
      code: Codes.code(:errors_elsewhere),
      message:
        "the program has #{if length(errors) == 1, do: "an error", else: "errors"} at rule modules whose " <>
          "diagnostics were not asked for: #{Enum.map_join(modules, ", ", &inspect/1)}",
      notes: [
        "#{Enum.join(codes, ", ")}: a program is checked whole, and an error at any rule " <>
          "module it includes refuses it"
      ],
      help:
        "check the program with `of: :all` to read them, or check those modules' own " <>
          "project: the errors are theirs to mend"
    }
  end

  @doc """
  What each program's check found, read as one project's: `checked`
  holds, for each program, the rule modules it was linked from and its
  diagnostics (`diagnostics/2`), and each program's diagnostics come back
  without the `H0311` warnings that are true of that program alone.

  A module several programs include is a library to each: a program
  that reads half of its relations leaves the other half unreached, and
  `diagnostics/2`, which sees one program, warns of each. Here a relation is
  unreached only when every program that was linked from its module
  says so. One that some program reads is that program's, and is
  reported in none.

  A relation a program reads that nothing in it derives (`H0312`) is
  often derived by rules of the project that the program does not
  include. Each such diagnostic comes back with a note naming the rule
  modules, of any program, whose rules or facts derive a relation of
  that name.
  """
  @spec project(%{program => {[module()], [Diagnostic.t()]}}) :: %{program => [Diagnostic.t()]}
        when program: term()
  defdelegate project(checked), to: Herbrand.Check.Project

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
    {flat, ambiguous, unresolved} = resolved(flat, ctx)
    {flat, binding_faults} = Bindings.check(flat, relations, ctx)
    # A fault of the rule a binding stands for says which binding.
    ctx = Map.put(ctx, :bindings, Map.new(flat.bindings, &{{&1.id, &1.via}, &1}))
    # A statement with a term of no known union is at fault there, and
    # is not typed with a union guessed for it.
    ctx = Map.put(ctx, :unresolved, unresolved)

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

    # The relation of each demanded relation's keys, with the relation
    # whose keys they are: a rule that asks is typed against its columns.
    asked =
      for %{demand: %{relation: asked}, name: name} <- flat.relations,
          into: %{},
          do: {Herbrand.Name.key(asked), Herbrand.Name.local(name)}

    ctx = Map.put(ctx, :asked, asked)

    demand_faults =
      for {severity, fault, origin} <- demand.faults,
          do: Report.diagnostic(severity, fault, origin, ctx)

    {inline, broken, inline_faults} = inline(flat, relations, io, env, broken, ctx)
    {entries, rule_faults} = rules(flat.rules, env, broken, inline, ctx)
    {facts, fact_faults} = facts(flat.facts, env, broken, ctx)
    facts = Map.drop(facts, Map.keys(inline.gone))
    {entries, dropped, facts, fold_faults} = fold(entries, facts, ctx)

    live = live(entries, facts, io)

    state = %{
      entries: entries,
      dropped: dropped,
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
  # gives a union is reported here, once, and its statement is typed no
  # further: read on as the first union's, the term would be reported
  # again wherever that guess meets the union its use asks for. Answers
  # the statements with such a term too, by where they are written.
  defp resolved(flat, ctx) do
    resolve =
      Herbrand.Typing.context(
        Schema.new(for({decl, _origin} <- flat.types, do: decl)),
        for(relation <- flat.relations, do: {relation.name, relation.fields})
      )

    {rules, {rule_faults, unresolved}} =
      Enum.map_reduce(flat.rules, {[], MapSet.new()}, &resolved(&1, &2, resolve, ctx))

    {facts, {faults, unresolved}} =
      Enum.map_reduce(flat.facts, {rule_faults, unresolved}, &resolved(&1, &2, resolve, ctx))

    {%{flat | rules: rules, facts: facts}, Enum.reverse(faults), unresolved}
  end

  defp resolved({statement, origin}, {faults, unresolved}, resolve, ctx) do
    {statement, ambiguities} = Resolve.statement(statement, resolve)
    unresolved = if ambiguities == [], do: unresolved, else: MapSet.put(unresolved, origin)

    faults =
      Enum.reduce(ambiguities, faults, fn {name, unions}, faults ->
        fault = %{
          code: :ambiguous_constructor,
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

    {{statement, origin}, {faults, unresolved}}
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
              code: :duplicate_relation,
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
                fault.code in [
                  :lattice_columns,
                  :lattice_unordered,
                  :witness_without_lattice,
                  :witness_unordered
                ] and elem(fault.at, 1) in said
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
        code: :value_operation,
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
              code: :lattice_unordered,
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
            code: :lattice_columns,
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
          code: :input_tuple_column,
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
            code: Codes.code(:no_output),
            message: "the program has no output, so nothing it derives could be read",
            help: Codes.fix(:no_output)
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
              code: :duplicate_directive,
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
    declared = for {_key, %{name: declared}} <- relations, do: declared

    %{
      code: :unknown_relation,
      message: "no relation is named `#{name}`",
      at: {path, name},
      label: "#{reader} `#{name}`",
      help: Demand.undemanded(name, declared) || Types.nearest(name, declared)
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

  # An inline relation with no rule is one fault; one that is also what
  # only a computed relation can be is another.
  defp inline_code("has no rule"), do: :inline_without_rule
  defp inline_code(_declared), do: :inline_declared

  # What an inline relation cannot be: it has no rows of its own to be
  # given, written, limited or chosen among (`H0901`).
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
        code: inline_code(why),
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
  # alone, would be written into itself for ever (`H0903`).
  defp inline_cycles(all, relations, ctx) do
    reads = Pass.Inline.reads(all)

    for {key, _rules} <- Enum.sort(all),
        through = inline_cycle(reads[key], reads, key, [key]),
        %{} = entry <- [Map.get(relations, key)] do
      names = Enum.map_join(through, ", which reads ", &"`#{Map.fetch!(relations, &1).name}`")

      fault = %{
        code: :inline_cycle,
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
            code: :computed_in_test,
            message: "`#{var}` is a computed value, and stands in an atom that only tests",
            at: {path, var}
          }
        ]

      {:error, {:computed_in_term, value, path}} ->
        [
          %{
            code: :computed_in_test,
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
  # make (`H0507`), read where the rule is written: a cast that an inline
  # relation's rule wrote is that rule's, whichever rule reads it.
  defp sealed_casts(_rule, _origin, %{sealed: sealed, members: members}, _ctx)
       when map_size(sealed) == 0 and map_size(members) == 0,
       do: []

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
  # head's relation does not make (`H0507`), read as the casts are: in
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

    expanded =
      rule
      |> Normal.expand(inline.env)
      |> Enum.reject(&is_map_key(inline.gone, Herbrand.Name.key(&1.relation)))

    case as_written(rule, origin, env, broken, inline, ctx) do
      [] ->
        {entries, faults} = written_in(expanded, origin, env, broken, {extends?, tier}, ctx)

        # What a negated inline test leaves with no value is a matter
        # of safety, said where safety is (`safety/2`).
        entries =
          if inline.env == nil do
            entries
          else
            Enum.zip_with(entries, expanded, fn entry, normal ->
              Map.put(entry, :negated, negated_unbound(rule, normal, inline))
            end)
          end

        {entries, faults}

      faults ->
        entries =
          for normal <- expanded do
            %{rule: canonical(normal), origin: origin, ok?: false, extends?: extends?, tier: tier}
          end

        {entries, faults}
    end
  end

  # An inline relation is a relation, and an atom of one is an atom: its
  # arguments are of its columns' types, as any atom's are, whatever the
  # relation's rules would make of another type written in. So a rule
  # that reads one is typed first as it is written, the inline atoms
  # as atoms of the relations they name. Each inline rule is widened
  # once, by its relation's columns (`Herbrand.Elaborate`), and a reader
  # whose arguments are of other types would be given casts that are
  # not its own: an integer of another width than its column is refused
  # here (`H0401`), where an engine of widths would refuse the rule
  # written in. A rule at fault as written is not read written in.
  defp as_written(rule, origin, env, broken, inline, ctx) do
    if inline.env != nil and Pass.Inline.reads?(rule.body, inline.env) do
      for normal <- Normal.expand(rule),
          normal = canonical(normal),
          not is_map_key(inline.gone, normal.relation),
          not (touches?(normal, broken) or unknown?(normal, env.relations) or
                 MapSet.member?(ctx.unresolved, origin)),
          fault <- written_faults(normal, env),
          uniq: true do
        Report.diagnostic(:error, asking(fault, normal.relation, ctx), origin, ctx)
      end
    else
      []
    end
  end

  defp written_faults(normal, env) do
    with {:ok, substituted} <- Normal.substitute(normal),
         {:error, %{} = fault} <- Types.check_rule(substituted, env) do
      [fault]
    else
      _checked_or_at_fault_where_it_is_written_in -> []
    end
  end

  # A negated atom of an inline relation of tests is written in as the
  # tests that fail, and an equality among them (`not apart(x, y)`, with
  # `rule apart(u, v), do: u != v`, is `x = y`) would give a variable
  # the negation only reads a value. A negation tests values something
  # else gave, an inline relation's as any (`H0602`): each variable of
  # the atom has a value in the rule written in with that atom's own
  # literals left out.
  defp negated_unbound(rule, normal, inline) do
    for {path, relation, vars} <- negated_tests(rule.body, [], inline.env),
        rest = Enum.reject(normal.body, &(pred_path(&1) == path)),
        var <- vars,
        not valued?(var, %{normal | body: rest}, relation, path),
        uniq: true do
      %{
        code: :unbound_read,
        message:
          "`#{var}` is read by the negated atom `#{relation}` and bound by no positive atom",
        at: {path, var},
        label: "`#{var}` has no value here",
        notes: [
          "a negation and a comparison test values that a positive atom or an equality gave"
        ]
      }
    end
  end

  # The negated atoms of inline relations of tests that a body holds,
  # at any depth of `or`: each one's path, relation and variables.
  defp negated_tests(literals, prefix, env) do
    literals
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {%IR.Or{alternatives: alternatives}, index} ->
        alternatives
        |> Enum.with_index()
        |> Enum.flat_map(fn {alternative, alt} ->
          negated_tests(alternative, prefix ++ [{:body, index}, {:alt, alt}], env)
        end)

      {%IR.Not{literal: %IR.Atom{relation: name, args: args}} = negation, index} ->
        if is_list(args) and Pass.Inline.negated_test?(negation, env),
          do: [{prefix ++ [{:body, index}], name, Enum.uniq(IR.variables(args))}],
          else: []

      _other ->
        []
    end)
  end

  defp pred_path(pred), do: elem(pred, tuple_size(pred) - 1)

  # Whether a rule gives `var` a value: asked as a negated atom that
  # reads it alone, which an equality may have given a computed value
  # (no variable to bind) or another variable's.
  defp valued?(var, normal, relation, path) do
    asked = {:atom, :negative, relation, [%IR.Var{name: var}], path}

    case Normal.substitute(%{normal | body: normal.body ++ [asked]}) do
      {:ok, %{body: body}} ->
        bound = Normal.bound(body)

        Enum.all?(body, fn
          {:atom, :negative, ^relation, [arg], ^path} ->
            Enum.all?(Normal.vars(arg), &is_map_key(bound, &1))

          _other ->
            true
        end)

      {:error, _computed} ->
        true
    end
  end

  defp written_in(expanded, origin, env, broken, {extends?, tier}, ctx) do
    Enum.map_reduce(expanded, [], fn normal, faults ->
      normal = canonical(normal)

      # An inline relation's rule that reads no relation of the program
      # is at fault where it is written, and so is no rule to type where
      # it is written in.
      with false <-
             touches?(normal, broken) or unknown?(normal, env.relations) or
               MapSet.member?(ctx.unresolved, origin),
           {:ok, substituted} <- Normal.substitute(normal),
           :ok <- Types.check_rule(substituted, env) do
        {%{rule: substituted, origin: origin, ok?: true, extends?: extends?, tier: tier}, faults}
      else
        true ->
          {%{rule: normal, origin: origin, ok?: false, extends?: extends?, tier: tier}, faults}

        {:error, {:computed_in_atom, var, path}} ->
          fault = %{
            code: :computed_in_test,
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
            code: :computed_in_test,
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
          fault = asking(fault, normal.relation, ctx)

          {%{rule: normal, origin: origin, ok?: false, extends?: extends?, tier: tier},
           [Report.diagnostic(:error, fault, origin, ctx) | faults]}
      end
    end)
    |> then(fn {entries, faults} -> {entries, Enum.reverse(faults)} end)
  end

  # A rule that asks derives the relation of a demanded relation's keys,
  # whose columns the demand declared with the key columns' types. An
  # asker that holds the key in a column of a wider type is refused as
  # any rule that derives a narrower one is, and is told why the column
  # is narrow: the author declared no such relation.
  defp asking(%{code: :nominal_head} = fault, relation, %{asked: asked}) do
    case asked do
      %{^relation => demanded} ->
        note =
          "`#{Herbrand.Name.local(relation)}` holds the keys asked of `#{demanded}`, and " <>
            "each of its columns is of its key column's type: a rule that asks with a value " <>
            "of a wider type says the value is one of the key's type, with the cast"

        Map.update(fault, :notes, [note], &(&1 ++ [note]))

      _not_asking ->
        fault
    end
  end

  defp asking(fault, _relation, _ctx), do: fault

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

        is_map_key(broken, key) or MapSet.member?(ctx.unresolved, origin) ->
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
  # The rules that are gone are handed back apart: a rule that derives
  # nothing is still held to give each of its variables a value
  # (`safety/2`).
  defp fold(entries, facts, ctx) do
    {entries, {dropped, facts, faults}} =
      Enum.flat_map_reduce(entries, {[], facts, []}, fn
        {_index, %{ok?: false}} = entry, acc ->
          {[entry], acc}

        {index, %{rule: rule, origin: origin} = entry}, {dropped, facts, faults} ->
          case Normal.fold(rule) do
            {:keep, rule} ->
              {[{index, %{entry | rule: rule}}], {dropped, facts, faults}}

            :drop ->
              {[], {[{index, entry} | dropped], facts, faults}}

            :fact ->
              {[], {dropped, Map.put(facts, rule.relation, true), faults}}

            :no_rows ->
              fault = Safety.no_rows(rule.head)
              {[], {dropped, facts, [Report.diagnostic(:error, fault, origin, ctx) | faults]}}
          end
      end)

    {entries, Enum.reverse(dropped), facts, Enum.reverse(faults)}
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
    kept =
      for {index, %{rule: rule, origin: origin, ok?: true} = entry} <- state.entries,
          fault <- List.wrap(Safety.check(rule)) ++ Map.get(entry, :negated, []) do
        unsafe(fault, rule, origin, is_map_key(state.live.rules, index), state, ctx)
      end

    kept ++ impossible(state, ctx)
  end

  # A rule a false comparison of constants makes impossible derives
  # nothing, and FlowLog drops it unchecked. So does one that reads an
  # inline relation where a rule of the relation holds a constant the
  # atom holds another of: written in, the two are held equal
  # (`Herbrand.Pass.Inline.written/3`). It is a rule all the same:
  # a variable of its head or of a test that no literal binds has no
  # value whatever the comparison says, and the rule is at fault as it
  # would be with the comparison taken out, under a code of its own
  # (`H0614`), since FlowLog accepts it. Held of a rule whose relation
  # an output depends on, as for any other rule.
  defp impossible(state, ctx) do
    # What an output depends on is asked with the impossible rules in
    # their places: one may be all that reads another's relation.
    live =
      if state.dropped == [],
        do: state.live,
        else: live(state.entries ++ state.dropped, state.facts, state.io)

    for {index, %{rule: rule, origin: origin} = entry} <- state.dropped,
        %{code: code} = fault <- [Safety.check(rule) | Map.get(entry, :negated, [])],
        code in [:unbound_head, :unbound_read, :wildcard_value] do
      live? = is_map_key(live.rules, index)

      note =
        "a comparison of constants in this rule never holds, its own or one an inline " <>
          "relation's rule comes to where it is written in, so an engine drops the rule"

      fault = %{fault | code: :impossible_unbound}
      fault = Map.update(fault, :notes, [note], &(&1 ++ [note]))
      unsafe(fault, rule, origin, live?, state, ctx)
    end
  end

  defp unsafe(fault, rule, origin, live?, state, ctx) do
    fault = alone(fault, rule, state)

    if live? do
      Report.diagnostic(:error, fault, origin, ctx)
    else
      fault = Map.update(fault, :notes, [@dead_note], &(&1 ++ [@dead_note]))
      Report.diagnostic(:warning, fault, origin, ctx)
    end
  end

  # An inline relation that a negation or an aggregate reads is read as
  # a relation, so a rule of it that leaves a variable to its reader is
  # at fault where any other rule would be, and says why (`H0904`).
  defp alone(%{code: code} = fault, rule, state)
       when code in [:unbound_head, :unbound_read, :no_positive_atom, :wildcard_value] do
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
      |> Map.put(:code, :inline_not_alone)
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
  defp features({live, graph}, state, ctx) do
    entries = Map.new(state.entries)
    sound = for {index, _rule} = entry <- live, Map.fetch!(entries, index).ok?, do: entry

    by_rule =
      Features.tiers(state.entries, state.relations, state.io.inputs) ++
        Features.recursive(live, graph, state.relations) ++
        Features.carried(sound, graph, state.relations)

    inputs =
      for {key, %{name: name, columns: columns, origin: origin}} <- state.relations,
          is_map_key(state.io.inputs, key),
          column = Enum.find(columns, & &1.witness) do
        fault = %{
          code: :witness_on_input,
          message: "relation `#{name}` has a witness column, `#{column.name}`, and is an input",
          at: {[], column.name},
          notes: [
            "an input's rows are given, not chosen: a program that reads the relation " <>
              "another solved takes its columns as they are"
          ]
        }

        Report.diagnostic(:error, fault, origin, ctx)
      end

    # A relation's tiers as `Herbrand.Pass.Prefer` counts them over the
    # program it lowers (each rule's, and 0 for a fact), to name here the
    # relations that pass will make. The two counts are over different
    # forms of the program; what tier a rule or a fact is in changes in
    # both, in the same commit.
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
            {:negation_in_recursion, "`#{read}` is negated inside the recursion that derives it",
             "`#{read}` is still being derived when `#{head}` reads its absence",
             "a negation reads a relation that is complete: negate in a rule after the " <>
               "recursion, or derive `#{read}` without reading `#{head}`"}

          :aggregate ->
            {:aggregate_in_recursion, "`#{read}` is counted inside the recursion that derives it",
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

  @doc """
  The diagnostic of rule modules that did not link, at the module, file
  and line the error names, with the nearest name as help when a
  relation or a field was not found.
  """
  @spec link_error(Link.Error.t()) :: Diagnostic.t()
  defdelegate link_error(error), to: Structure
end
