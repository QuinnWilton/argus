defmodule Herbrand.Program.Error do
  @moduledoc """
  A program whose names do not resolve: what kind of fault, the name at
  fault as the program spells it, a message that says both, and the id
  of the statement at fault when the fault has one.
  """

  defexception [:kind, :name, :message, :id]

  @type kind ::
          :unknown_component
          | :circular_inheritance
          | :circular_instantiation
          | :duplicate_relation
          | :duplicate_type
          | :duplicate_directive
          | :undeclared_relation
          | :unresolved_instance
          | :unknown_type
          | :recursive_type

  @type t :: %__MODULE__{
          kind: kind(),
          name: String.t(),
          message: String.t(),
          id: Herbrand.IR.id() | nil
        }
end

defmodule Herbrand.Program.Manifest do
  @moduledoc """
  What a solve of a program reads, writes and keeps, as FlowLog resolves
  it.

    * `inputs` — the `.input` relations some output depends on, each with
      the file it is read from and its columns' types. An input nothing
      reaches is not here: FlowLog prunes it before planning.
    * `outputs` — the `.output` relations, each with the file it is
      written to and its columns' types.
    * `limits` — the relations held to a number of rows (`.limitsize`).
    * `relations` — every relation the solve keeps, component instances'
      included (`instance.relation`), with its columns' names and types.

  Each list is in FlowLog's order: top-level declarations as written, then
  each instance's relations, instances in the order they are made.

  `published/1` names the outputs another program can read as inputs.

  An input's or output's column type is named as a FlowLog engine's host
  names it (`"symbol"`, `"number"`, `"int64"`); a relation's as FlowLog
  prints it (`"string"`, `"int32"`, `"(string, int32)"` for a tuple).
  """

  @enforce_keys [:inputs, :outputs, :limits, :relations]
  defstruct [:inputs, :outputs, :limits, :relations]

  @type io :: %{name: String.t(), file: String.t(), columns: [String.t()]}

  @typedoc """
  An output another program can read as an input: `name` is the name
  that program's relation has (the file's name without its extension),
  `output` the relation written here, which is usually the same.
  """
  @type published :: %{
          name: String.t(),
          output: String.t(),
          file: String.t(),
          columns: [String.t()]
        }

  # The extension of the file an input is read from when it names none.
  @input_extension ".facts"

  @doc """
  The program's published relations: the outputs it writes to a file an
  input is read from (`name.facts`), which is how one program hands a
  relation to the programs that run after it. An input relation `name`
  of such a program reads the file, whatever the relation that wrote it
  is called here.
  """
  @spec published(t()) :: [published()]
  def published(%__MODULE__{outputs: outputs}) do
    for %{name: output, file: file, columns: columns} <- outputs,
        Path.extname(file) == @input_extension do
      %{name: Path.rootname(file), output: output, file: file, columns: columns}
    end
  end

  @type t :: %__MODULE__{
          inputs: [io()],
          outputs: [io()],
          limits: [{String.t(), non_neg_integer()}],
          relations: [%{name: String.t(), columns: [%{name: String.t(), type: String.t()}]}]
        }
end

defmodule Herbrand.Program do
  @moduledoc """
  A program resolved as a whole: components instantiated, every relation
  reference bound to a declaration, and from that, the program's manifest.

  Resolution follows FlowLog's, so that the manifest computed here is the
  one the engine works to:

    * names are matched without regard to case;
    * an instance's relations are named `instance.relation`, nested
      instances `outer.inner.relation`;
    * inside a component a bare name is the component's own relation if it
      declares one (shadowing a global of that name), else a relation of an
      enclosing instance, else a global; a dotted name starts at an
      instance made in the component, else at an enclosing or top-level
      instance;
    * a child component's statements follow its parent's;
    * a relation is kept when an output depends on it, through any atom of
      a rule's body, negated and aggregated ones included.

  One thing FlowLog does that this does not: it evaluates comparisons of
  constants, and a rule with one that is false derives nothing and demands
  nothing. Such a rule counts here as any other, so an input reached only
  through it is listed where FlowLog would prune it.

  ## Declaring a program

  A program is rule modules linked from an entry module. A module names
  one:

      defmodule MyApp.Reachability do
        use Herbrand.Program, entry: MyApp.Rules.Reach
      end

  `link/1` and `check/1` take such a module, and the `:herbrand` Mix
  compiler (`Mix.Tasks.Compile.Herbrand`) checks every one a project
  defines. The options:

    * `:entry` — the rule module (`Herbrand.Rules`) the program is
      linked from, named in full: an alias is not expanded, so the
      program module does not depend on its rules at compile time;
    * `:name` — what to call the program in reports (default: the
      module's last part, in snake case);
    * `:interface` — whether the program must be one an incremental
      engine can host (default `true`; see `Herbrand.Check`);
    * `:closed` — whether every relation the program reads must be
      derived in it or given to it (default `true`; see `Herbrand.Check`);
    * `:lints` — the project's own checks of the program
      (`Herbrand.Lint`), as modules named in full (default none).

  The module answers `__herbrand_program__/0` with these as a map.

  A program is checked as written. An engine that does not hold every
  feature the program uses (a preference, witness columns) is given it
  lowered: `lower/2`, which runs the passes of `Herbrand.Pass` the
  engine needs.
  """

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.Check
  alias Herbrand.Check.Normal
  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Program.Error
  alias Herbrand.Program.Manifest
  alias Herbrand.Values.Schema

  @typedoc "What a program module declares."
  @type declaration :: %{
          entry: module(),
          name: String.t(),
          interface: boolean(),
          closed: boolean(),
          lints: [module()]
        }

  defmacro __using__(opts) do
    env = __CALLER__

    if not Keyword.keyword?(opts) or not Keyword.has_key?(opts, :entry) do
      raise CompileError,
        file: env.file,
        line: env.line,
        description: "a program names its entry module: `use Herbrand.Program, entry: Some.Rules`"
    end

    # An option misspelt would be left at its default, and the program
    # checked as another program than the one its author wrote.
    case Keyword.keys(opts) -- [:entry, :name, :interface, :closed, :lints] do
      [] ->
        :ok

      unknown ->
        raise CompileError,
          file: env.file,
          line: env.line,
          description:
            "a program's options are `entry:`, `name:`, `interface:`, `closed:` and `lints:`, " <>
              "not " <> Enum.map_join(unknown, ", ", &"`#{&1}:`")
    end

    # A module named in full: an alias is not expanded, so the program
    # module depends on neither its rules nor its lints at compile time.
    named = fn option, ast ->
      case ast do
        {:__aliases__, _meta, [first | _] = parts} when is_atom(first) ->
          Module.concat(parts)

        atom when is_atom(atom) and atom not in [nil, true, false] ->
          atom

        other ->
          raise CompileError,
            file: env.file,
            line: env.line,
            description: "`#{option}:` takes a module's name, not `#{Macro.to_string(other)}`"
      end
    end

    entry = named.(:entry, Keyword.fetch!(opts, :entry))

    lints =
      case Keyword.get(opts, :lints, []) do
        lints when is_list(lints) ->
          Enum.map(lints, &named.(:lints, &1))

        other ->
          raise CompileError,
            file: env.file,
            line: env.line,
            description: "`lints:` takes a list of modules, not `#{Macro.to_string(other)}`"
      end

    default = env.module |> Module.split() |> List.last() |> Macro.underscore()
    name = Keyword.get(opts, :name, default)
    interface = Keyword.get(opts, :interface, true)
    closed = Keyword.get(opts, :closed, true)

    if not is_binary(name) or not is_boolean(interface) or not is_boolean(closed) do
      raise CompileError,
        file: env.file,
        line: env.line,
        description: "`name:` takes a string, and `interface:` and `closed:` a boolean each"
    end

    declaration =
      Macro.escape(%{
        entry: entry,
        name: name,
        interface: interface,
        closed: closed,
        lints: lints
      })

    quote do
      # Kept in the compiled module, so that a build finds the programs
      # of a project by reading its files, without loading them.
      Module.register_attribute(__MODULE__, :herbrand_program, persist: true)
      @herbrand_program true

      @doc false
      @spec __herbrand_program__() :: Herbrand.Program.declaration()
      def __herbrand_program__, do: unquote(declaration)
    end
  end

  @doc "Whether `module` is a loaded program module."
  @spec program?(module()) :: boolean()
  def program?(module) when is_atom(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :__herbrand_program__, 0)
  end

  @doc """
  The program a program module declares, linked from its entry module,
  with where each statement was written, or why it does not link.
  """
  @spec link(module()) :: {:ok, Link.Linked.t()} | {:error, Link.Error.t()}
  def link(module) when is_atom(module), do: Link.trace(declared!(module).entry)

  @doc """
  The program a program module declares, linked and lowered for an
  engine (`Herbrand.Pass.lower/3`): what `Herbrand.FlowLog.Emit` writes
  for FlowLog, each statement still with the module it was written in.
  The program is checked as it declares itself (`interface:`,
  `closed:`), since a pass is given a program the checker accepts: one
  that does not link is the linker's error, and one the checker refuses
  is its diagnostics.
  """
  @spec lower(module(), Herbrand.Pass.engine()) ::
          {:ok, Herbrand.Lowered.t()} | {:error, Link.Error.t() | [Diagnostic.t()]}
  def lower(module, engine) when is_atom(module) and is_atom(engine) do
    %{interface: interface, closed: closed} = declared!(module)

    with {:ok, linked} <- link(module),
         {:ok, elaborated} <- Check.check(linked, interface: interface, closed: closed),
         do: {:ok, Herbrand.Pass.lower(elaborated, engine)}
  end

  @doc """
  Every fault of the program a program module declares: the fault that
  kept it from linking, or what `Herbrand.Check.check/2` finds in the
  linked program, and then, when that is no error, what each of the
  program's lints finds in it (`c:Herbrand.Lint.program/1`).
  """
  @spec check(module()) :: [Diagnostic.t()]
  def check(module) when is_atom(module) do
    %{interface: interface, closed: closed, lints: lints} = declaration = declared!(module)

    missing_lints(module, lints) ++
      case link(module) do
        {:ok, linked} ->
          found = Check.diagnostics(linked, interface: interface, closed: closed)

          if Check.errors?(found) do
            found
          else
            program = lint_program(module, declaration, linked)

            found ++
              for lint <- lints,
                  Code.ensure_loaded?(lint),
                  function_exported?(lint, :program, 1),
                  diagnostic <- lint.program(program),
                  do: diagnostic
          end

        {:error, error} ->
          [Check.link_error(error)]
      end
  end

  # A lint a program names that checks nothing: a module that does not
  # load (a name misspelt), or one with neither of a lint's callbacks.
  # It would be skipped without a word, and the project's rule with it.
  defp missing_lints(module, lints) do
    for lint <- lints,
        why = missing_lint(lint),
        do: %Diagnostic{
          severity: :error,
          code: "H161",
          message: "#{inspect(module)} names the lint #{inspect(lint)}, which #{why}",
          notes: [
            "a lint is a module that defines `program/1`, `project/1` or both " <>
              "(`Herbrand.Lint`), named in full in `lints:`"
          ],
          help: "name a lint's module, or take #{inspect(lint)} out of `lints:`"
        }
  end

  defp missing_lint(lint) do
    cond do
      not Code.ensure_loaded?(lint) ->
        "is no module that can be loaded"

      not function_exported?(lint, :program, 1) and not function_exported?(lint, :project, 1) ->
        "defines neither `program/1` nor `project/1`, and so checks nothing"

      true ->
        nil
    end
  end

  @doc """
  What a project's programs show only together: a relation name that
  two of their rule modules declare (`declared_twice/1`), and then what
  the programs' lints find in the programs together
  (`c:Herbrand.Lint.project/1`): each lint is handed, once, every
  program of `modules` that names it and links. A program that does not
  link is left out, and `check/1` says why it does not.
  """
  @spec check_project([module()]) :: [Diagnostic.t()]
  def check_project(modules) when is_list(modules) do
    programs =
      for module <- modules,
          declaration = declared!(module),
          {:ok, linked} <- [link(module)],
          do: {declaration.lints, lint_program(module, declaration, linked)}

    lints = for {lints, _program} <- programs, lint <- lints, uniq: true, do: lint

    rule_modules =
      for {_lints, %{linked: %Link.Linked{modules: modules}}} <- programs,
          module <- Map.keys(modules),
          uniq: true,
          do: module

    declared_twice(rule_modules) ++
      for lint <- lints,
          Code.ensure_loaded?(lint),
          function_exported?(lint, :project, 1),
          named = for({lints, program} <- programs, lint in lints, do: program),
          diagnostic <- lint.project(named),
          do: diagnostic
  end

  @doc """
  A relation name that two of the rule modules declare at their top
  level, as an error (`H160`) at each declaration after the first, in
  the order of the modules' names, with the first as a label.

  The linker refuses a name declared twice in one program. Two modules
  that no program includes together are never linked together, so
  nothing else sees them give one name two meanings, or two shapes: a
  reader would have to know which file a rule is in to know what its
  atoms say, and a module that later includes both would not link. A
  component's members are its instances' and are not counted; names are
  compared as relations are referred to, whatever their case.
  """
  @spec declared_twice([module()]) :: [Diagnostic.t()]
  def declared_twice(modules) when is_list(modules) do
    declared =
      for module <- Enum.sort(Enum.uniq(modules)),
          Herbrand.Rules.rules?(module),
          spans = module.__herbrand__(:spans),
          {%IR.Relation{name: name}, index} <-
            Enum.with_index(module.__herbrand__(:ir).statements) do
        {Herbrand.Name.key(name),
         %Diagnostic.Span{
           file: Link.file(module),
           line: Map.get(spans, [index], 1),
           module: module,
           token: name
         }}
      end

    for {_key, [first | more]} <- Enum.group_by(declared, &elem(&1, 0), &elem(&1, 1)),
        more = Enum.reject(more, &(&1.module == first.module)),
        later <- more do
      %Diagnostic{
        severity: :error,
        code: "H160",
        message:
          "`#{later.token}` is declared by two rule modules of the project: " <>
            "#{inspect(first.module)} and #{inspect(later.module)}",
        span: later,
        label: "declared here",
        labels: [%Diagnostic.Label{span: first, message: "and first declared here"}],
        notes: [
          "no program includes both modules, so no link has seen the two together: a name " <>
            "means one relation across a project, or a rule's atoms depend on the file it is in"
        ],
        help:
          "rename one, or declare the relation once in a module both include " <>
            "(`shared: true` where one program derives what another reads)"
      }
    end
    |> Enum.sort_by(&{&1.span.file, &1.span.line})
  end

  defp lint_program(module, declaration, linked),
    do: %{module: module, name: declaration.name, entry: declaration.entry, linked: linked}

  defp declared!(module) do
    if not program?(module) do
      raise ArgumentError,
            "#{inspect(module)} declares no program (it does not `use Herbrand.Program`)"
    end

    module.__herbrand_program__()
  end

  @typedoc """
  What a relation reference resolves to: the fields of the one declaration
  it names, `:undeclared` when it names none, or `:ambiguous` when a
  component's statement names declarations of different fields in
  different instances. Fields differ by their names: a field of a type
  the instance's component declares is of another type in each
  instance, and the fields answered are one instance's.
  """
  @type resolved :: {:ok, [IR.Field.t()]} | :undeclared | :ambiguous

  @doc """
  The declaration behind every relation reference: by the id of the
  statement that holds it (a rule, a fact, a directive, at the top level
  or in a component), then by the reference as spelled.

  A component's statement is resolved in every instance made of the
  component and of those that inherit it. A component nothing
  instantiates is resolved as though instantiated once at the top level,
  so that a unit of components alone can still be read.

  Raises `Herbrand.Program.Error` when the program's components or
  declarations do not hold together (an unknown or circular component, a
  relation declared twice, an instance path that leads nowhere).
  """
  @spec declarations(IR.Program.t()) :: %{IR.id() => %{String.t() => resolved()}}
  def declarations(%IR.Program{statements: statements}) do
    {state, declared} = everywhere(statements)

    Enum.reduce(state.refs, %{}, fn {id, spelled, resolved}, acc ->
      found =
        case declared do
          %{^resolved => %{fields: fields}} -> {:ok, fields}
          _ -> :undeclared
        end

      Map.update(acc, id, %{spelled => found}, fn names ->
        Map.update(names, spelled, found, &if(same_fields?(&1, found), do: &1, else: :ambiguous))
      end)
    end)
  end

  # Two instances of one declaration differ where a field is of a type
  # the component declares (`walk.node` in one, `far.node` in the
  # other), and are one declaration to whoever reads a field by name.
  defp same_fields?({:ok, fields}, {:ok, others}),
    do: Enum.map(fields, & &1.name) == Enum.map(others, & &1.name)

  defp same_fields?(found, other), do: found == other

  @doc """
  The relations behind every relation reference: by the id of the
  statement that holds it, then by the reference as spelled, each
  relation it resolves to as `instantiate/1` gives relations. A
  top-level statement's reference resolves to one. A component's
  resolves to one in each instance made of the component, which are
  instances of one declaration unless the name is the component's own
  in one and an enclosing scope's in another. A reference to no
  declaration has no entry.

  A component nothing instantiates is resolved as `declarations/1`
  resolves it, and the same errors are raised.
  """
  @spec resolutions(IR.Program.t()) :: %{IR.id() => %{String.t() => [declared(), ...]}}
  def resolutions(%IR.Program{statements: statements}) do
    {state, declared} = everywhere(statements)

    Enum.reduce(state.refs, %{}, fn {id, spelled, resolved}, acc ->
      case declared do
        %{^resolved => relation} ->
          Map.update(acc, id, %{spelled => [relation]}, fn names ->
            Map.update(names, spelled, [relation], &Enum.uniq(&1 ++ [relation]))
          end)

        _undeclared ->
          acc
      end
    end)
  end

  # The flat program with what no instance reached resolved too: each
  # such component as its own instance, under a name no program can
  # spell. With it, every relation by its key.
  defp everywhere(statements) do
    state = flatten(statements)

    instantiated =
      for {[index | _], _spelled, _resolved} <- state.refs, into: %{}, do: {index, true}

    state =
      statements
      |> Enum.with_index()
      |> Enum.reduce(state, fn
        {%IR.Component{name: name}, index}, state when not is_map_key(instantiated, index) ->
          init = %IR.Init{name: "?" <> name, component: name}
          instantiate(state, "", top_instances(statements), %{}, {init, [index]}, [])

        _other, state ->
          state
      end)

    {state, declared(Enum.reverse(state.top) ++ Enum.reverse(state.instantiated))}
  end

  @typedoc """
  Where an instantiated statement came from: its statement's id in the
  program, and the instances it was made through, as the ids of their
  `Herbrand.IR.Init` statements, outermost first (none at the top level).
  """
  @type origin :: %{id: IR.id(), via: [IR.id()]}

  @typedoc """
  A relation of the flat program: its declaration under the name it has
  there (`key` is the name in lower case), with the id of the statement
  that declares it and the instances it was made through. `demand` is
  the relation's demand (`Herbrand.IR.Relation`), the demand relation
  under the name it has in the flat program and as the declaration
  spells it, or `nil`.
  """
  @type declared :: %{
          key: String.t(),
          name: String.t(),
          fields: [IR.Field.t()],
          mode: IR.mode() | nil,
          library: boolean(),
          shared: boolean(),
          prefer: [String.t()] | nil,
          inline: boolean(),
          demand: %{relation: String.t(), spelled: String.t(), columns: [String.t()]} | nil,
          id: IR.id(),
          via: [IR.id()]
        }

  @typedoc """
  A program with its components instantiated: every relation and type
  under the name it has in the flat program (`instance.relation`), and
  every rule, fact and directive of the top level and of each instance
  with its relation references rewritten to those names.

  A rule or a fact of a demanded relation is read with its guard
  written after its body (`Herbrand.Pass.Demand`), a fact as the rule
  that makes it. `unguarded` holds the rules that derive a demanded
  relation and could not be read so: a rule of several heads, a
  component's rule of a relation its component does not declare, and
  the rule a binding of an instance stands for.
  """
  @type instantiated :: %{
          relations: [declared()],
          types: [{IR.TypeDecl.t(), origin()}],
          rules: [{IR.Rule.t(), origin()}],
          facts: [{IR.Fact.t(), origin()}],
          inputs: [{IR.Input.t(), origin()}],
          outputs: [{IR.Output.t(), origin()}],
          limits: [{IR.Limit.t(), origin()}],
          bindings: [binding()],
          unguarded: [{IR.Rule.t(), origin()}]
        }

  @typedoc """
  A member an instance gives a relation (`Herbrand.IR.Init`): the
  instance and its component, the member and the relation as written,
  the names the two have in the flat program (`bound`, `to`), the id of
  the rule the binding stands for and the instances it is made through
  (as an `t:origin/0`), and the instances a statement of the component
  is made through in this instance (`inside`).
  """
  @type binding :: %{
          instance: String.t(),
          component: String.t(),
          member: String.t(),
          relation: String.t(),
          bound: String.t(),
          to: String.t(),
          id: IR.id(),
          via: [IR.id()],
          inside: [IR.id()]
        }

  @doc """
  The program with its components instantiated, as FlowLog's assembler
  flattens it, each statement with where it came from.

  A relation's `key` is its name in lower case, which is what references
  are matched on. A relation declared twice and a reference to no
  declaration are left as they are, for a checker to report. Raises
  `Herbrand.Program.Error` when the components themselves do not hold
  together (an unknown or circular component, an instance path that
  leads nowhere).

  With `demand: :declared` no guard is written: the rules are as their
  authors wrote them and each relation says its demand, for a reader
  that holds demand itself (`Herbrand.Reference`).
  """
  @spec instantiate(IR.Program.t(), demand: :read | :declared) :: instantiated()
  def instantiate(%IR.Program{statements: statements}, opts \\ []) do
    state = flatten(statements, Keyword.get(opts, :demand, :read))

    renamed =
      for {statement, id, via, resolve} <- Enum.reverse(state.statements) do
        {rename(statement, resolve), %{id: id, via: via}}
      end

    relations = Enum.reverse(state.top) ++ Enum.reverse(state.instantiated)

    %{
      relations: relations,
      types:
        for({decl, id, via} <- Enum.reverse(state.type_decls), do: {decl, %{id: id, via: via}}),
      rules: for({%IR.Rule{}, _origin} = entry <- renamed, do: entry),
      facts: for({%IR.Fact{}, _origin} = entry <- renamed, do: entry),
      inputs: for({%IR.Input{}, _origin} = entry <- renamed, do: entry),
      outputs: for({%IR.Output{}, _origin} = entry <- renamed, do: entry),
      limits: for({%IR.Limit{}, _origin} = entry <- renamed, do: entry),
      bindings: Enum.reverse(state.bindings),
      unguarded: unguarded(renamed, relations, state.guarded)
    }
  end

  # The rules that derive a demanded relation and were not read with
  # its guard.
  defp unguarded(renamed, relations, guarded) do
    demanded = for %{demand: %{}} = relation <- relations, into: %{}, do: {relation.key, true}

    if demanded == %{} do
      []
    else
      for {%IR.Rule{heads: heads}, %{id: id}} = entry <- renamed,
          not MapSet.member?(guarded, id),
          Enum.any?(heads, &is_map_key(demanded, key(&1.relation))),
          do: entry
    end
  end

  # A statement with every relation reference rewritten by `resolve`.
  @doc false
  @spec rename(IR.statement(), (String.t() -> String.t())) :: IR.statement()
  def rename(%IR.Rule{heads: heads, body: body} = rule, resolve) do
    %{
      rule
      | heads: Enum.map(heads, &rename_head(&1, resolve)),
        body: Enum.map(body, &rename_literal(&1, resolve))
    }
  end

  def rename(%{relation: relation} = statement, resolve),
    do: %{statement | relation: resolve.(relation)}

  # A head's own relation, and those an aggregate among its arguments reads.
  defp rename_head(%IR.Atom{relation: relation, args: args} = atom, resolve) do
    args =
      case args do
        {:named, named} ->
          {:named, for({field, value} <- named, do: {field, rename_expr(value, resolve)})}

        args ->
          Enum.map(args, &rename_expr(&1, resolve))
      end

    %{atom | relation: resolve.(relation), args: args}
  end

  defp rename_literal(%IR.Atom{relation: relation} = atom, resolve),
    do: %{atom | relation: resolve.(relation)}

  defp rename_literal(%IR.Not{literal: literal} = negation, resolve),
    do: %{negation | literal: rename_literal(literal, resolve)}

  defp rename_literal(%IR.Or{alternatives: alternatives} = disjunction, resolve) do
    alternatives =
      Enum.map(alternatives, fn all -> Enum.map(all, &rename_literal(&1, resolve)) end)

    %{disjunction | alternatives: alternatives}
  end

  defp rename_literal(%{left: left, right: right} = literal, resolve),
    do: %{literal | left: rename_expr(left, resolve), right: rename_expr(right, resolve)}

  # Only an aggregate holds atoms inside a value.
  defp rename_expr(%IR.Aggregate{target: target, body: body} = aggregate, resolve) do
    %{
      aggregate
      | target: target && rename_expr(target, resolve),
        body: Enum.map(body, &rename_literal(&1, resolve))
    }
  end

  defp rename_expr(%IR.BinOp{left: left, right: right} = op, resolve),
    do: %{op | left: rename_expr(left, resolve), right: rename_expr(right, resolve)}

  defp rename_expr(%IR.Call{args: args} = call, resolve),
    do: %{call | args: Enum.map(args, &rename_expr(&1, resolve))}

  defp rename_expr(%IR.Tuple{elements: elements} = tuple, resolve),
    do: %{tuple | elements: Enum.map(elements, &rename_expr(&1, resolve))}

  defp rename_expr(%struct{} = term, resolve) when struct in [IR.Construct, IR.Cons],
    do: IR.map_parts(term, &rename_expr(&1, resolve))

  defp rename_expr(%IR.Cast{expr: inner} = cast, resolve),
    do: %{cast | expr: rename_expr(inner, resolve)}

  defp rename_expr(other, _resolve), do: other

  @doc """
  The program with rows given to some of its inputs written into it: each
  relation `rows` names holds exactly those rows, as facts, and is no
  input any more, so a solve reads no file for it.

  It is how a host hands a program its own options (a threshold, the
  names it should leave out) without a file for each: the program
  declares the relation and `input`s it as it would any other, and the
  host gives the rows where it solves. The program that comes back is
  another program, with another text, so whatever a host keys a solve
  by the program's text is keyed by the rows too.

      relation skipped(name: symbol), mode: :mutable
      input skipped

      Herbrand.Program.given(program, %{skipped: [["init"], ["terminate"]]})

  A row is a list with a value for each column, as
  `Herbrand.Reference.solve/3` takes it: text for a `symbol` (or a
  subtype of it), an integer for a number, a boolean, a float, a tuple
  that starts with a constructor's name for a union's value
  (`{:mfa, "Mod", "name", 1}`), a list for a list's, and a tuple of the
  fields' values for a record's. A relation given no rows holds none.

  Raises `ArgumentError` for a name that is no input the program
  declares outside its components, rows that are no list, a relation
  given twice under names that differ only in case, a row with a column
  too many or too few, and a term that is no value of its column's
  type: a number outside the type's width, a string that is no member
  of a closed type, and a list longer than its type's `max:` among
  them.
  """
  @spec given(IR.Program.t(), %{optional(atom() | String.t()) => [[term()]]}) :: IR.Program.t()
  def given(%IR.Program{statements: statements} = program, rows) when is_map(rows) do
    rows =
      Enum.reduce(rows, %{}, fn {name, rows}, given ->
        name = to_string(name)

        if not is_list(rows) or List.improper?(rows) do
          raise ArgumentError,
                "the rows given to `#{name}` are a list of rows, not #{inspect(rows)}"
        end

        # Names are matched without regard to case, so two that differ
        # only by it are one relation given twice.
        key = key(name)

        case given do
          %{^key => {other, _rows}} ->
            raise ArgumentError,
                  "rows are given to `#{other}` and to `#{name}`, which are one relation"

          _first ->
            Map.put(given, key, {name, rows})
        end
      end)

    inputs = for %IR.Input{relation: name} <- statements, into: %{}, do: {key(name), true}

    declared =
      for %IR.Relation{name: name} = relation <- statements, into: %{}, do: {key(name), relation}

    schema = Schema.new(program)

    facts =
      for {key, {name, rows}} <- Enum.sort(rows), row <- rows do
        relation = given_relation!(declared, inputs, key, name)
        given_fact(relation, row, schema)
      end

    for {key, {name, _rows}} <- rows, do: given_relation!(declared, inputs, key, name)

    kept =
      Enum.flat_map(statements, fn
        %IR.Input{relation: name} = input ->
          if is_map_key(rows, key(name)), do: [], else: [input]

        # FlowLog takes `mutable` of an input alone.
        %IR.Relation{name: name} = relation ->
          if is_map_key(rows, key(name)), do: [%{relation | mode: nil}], else: [relation]

        other ->
          [other]
      end)

    %{program | statements: kept ++ facts}
  end

  defp given_relation!(declared, inputs, key, name) do
    case declared do
      %{^key => relation} when is_map_key(inputs, key) ->
        relation

      %{^key => _derived} ->
        raise ArgumentError,
              "`#{name}` is no input of the program: rows are given to a relation the " <>
                "program declares and names in an `input`"

      _undeclared ->
        raise ArgumentError, "the program declares no relation `#{name}` to give rows to"
    end
  end

  defp given_fact(%IR.Relation{name: name, fields: fields}, row, schema) do
    if not is_list(row) or length(row) != length(fields) do
      raise ArgumentError,
            "a row of `#{name}` is a list of #{length(fields)} values " <>
              "(#{Enum.map_join(fields, ", ", & &1.name)}), not #{inspect(row)}"
    end

    args =
      for {%IR.Field{name: field, type: type}, value} <- Enum.zip(fields, row) do
        given_value(value, type, schema, "`#{name}.#{field}`")
      end

    %IR.Fact{relation: name, args: args}
  end

  # A value as the constant a fact holds, by the type of its place. It
  # is held to what the checker holds a constant written there to (the
  # width of a number, the members of a closed type, the bound of a
  # list): the program was checked before the rows were known, and
  # nothing reads the facts they become again.
  defp given_value(value, type, schema, place) do
    kind = Schema.kind(schema, type)

    with {:list, name, _element} <- kind,
         true <- is_list(value) and not List.improper?(value),
         max when is_integer(max) <- Schema.max(schema, name),
         true <- length(value) > max do
      raise ArgumentError,
            "#{inspect(value)} is a list of #{length(value)}, and `#{name}`, which #{place} " <>
              "holds, is a list of at most #{max}"
    end

    given_value(kind, value, type, schema, place)
  end

  defp given_value({:scalar, :symbol}, text, type, schema, place) when is_binary(text) do
    case closed_members(schema, type) do
      {closed, members} ->
        if text not in members do
          raise ArgumentError,
                "#{inspect(text)} is no member of the closed type `#{closed}`, which #{place} " <>
                  "holds (it is one of #{Enum.map_join(members, ", ", &inspect/1)})"
        end

      nil ->
        :ok
    end

    %IR.Str{value: text}
  end

  defp given_value({:scalar, :bool}, bool, _type, _schema, _place) when is_boolean(bool),
    do: %IR.Bool{value: bool}

  defp given_value({:scalar, float}, number, _type, _schema, _place)
       when float in [:f32, :f64] and is_float(number),
       do: %IR.Float{text: :erlang.float_to_binary(number, [:short])}

  defp given_value({:scalar, integer}, number, _type, _schema, place)
       when integer not in [:symbol, :bool, :f32, :f64] and is_integer(number) do
    if not Herbrand.Reference.Value.fits?(number, integer) do
      raise ArgumentError,
            "#{number} is outside the width of the type `#{integer}`, which #{place} holds"
    end

    %IR.Int{value: number}
  end

  defp given_value({:union, union, constructors}, term, _type, schema, place)
       when is_tuple(term) and tuple_size(term) > 0 do
    [tag | values] = Tuple.to_list(term)

    case Enum.find(constructors, &(is_atom(tag) and &1.name == Atom.to_string(tag))) do
      %{fields: fields} when length(fields) == length(values) ->
        args =
          for {{field, type}, value} <- Enum.zip(fields, values),
              do: given_value(value, type, schema, place <> "'s `#{field}`")

        %IR.Construct{constructor: Atom.to_string(tag), args: args, type: union}

      _other ->
        no_value!(term, "the type `#{union}`", place)
    end
  end

  defp given_value({:list, _list, _element}, [], _type, _schema, _place), do: %IR.Nil{}

  defp given_value({:list, _list, element}, [head | tail], type, schema, place) do
    %IR.Cons{
      head: given_value(head, element, schema, place),
      tail: given_value(tail, type, schema, place)
    }
  end

  defp given_value({:tuple, fields}, term, _type, schema, place)
       when is_tuple(term) and tuple_size(term) == length(fields) do
    elements =
      for {{field, type}, value} <- Enum.zip(fields, Tuple.to_list(term)),
          do: given_value(value, type, schema, place <> "'s `#{field}`")

    %IR.Tuple{elements: elements}
  end

  defp given_value({:scalar, primitive}, value, _type, _schema, place),
    do: no_value!(value, "the type `#{primitive}`", place)

  defp given_value({kind, name, _of}, value, _type, _schema, place) when kind in [:union, :list],
    do: no_value!(value, "the type `#{name}`", place)

  defp given_value(_kind, value, _type, _schema, place), do: no_value!(value, "its type", place)

  # The closed type a column's type is or descends from, with its
  # members, or `nil` for a type that lists none.
  defp closed_members(schema, {lattice, type}) when lattice in [:min, :max, :witness],
    do: closed_members(schema, type)

  defp closed_members(schema, {:named, name}), do: closed_members(schema, name, [])
  defp closed_members(_schema, _unnamed), do: nil

  defp closed_members(%Schema{types: types} = schema, name, seen) do
    key = key(name)

    case types do
      %{^key => %IR.TypeDecl{name: declared, members: [_ | _] = members}} ->
        {declared, members}

      %{^key => %IR.TypeDecl{type: {:named, parent}}} ->
        if key in seen, do: nil, else: closed_members(schema, parent, [key | seen])

      _open_or_undeclared ->
        nil
    end
  end

  defp no_value!(value, type, place) do
    raise ArgumentError, "#{inspect(value)} is no value of #{type}, which #{place} holds"
  end

  @doc "The program's manifest, or why its names do not resolve."
  @spec manifest(IR.Program.t()) :: {:ok, Manifest.t()} | {:error, Error.t()}
  def manifest(%IR.Program{} = program) do
    {:ok, manifest!(program)}
  rescue
    error in Error -> {:error, error}
  end

  @doc "The program's manifest (`manifest/1`), raising `Herbrand.Program.Error`."
  @spec manifest!(IR.Program.t()) :: Manifest.t()
  def manifest!(%IR.Program{} = program) do
    linked = linked(program)
    needed = needed(linked)
    kept = Enum.filter(linked.relations, &MapSet.member?(needed, &1.key))

    %Manifest{
      inputs:
        for relation <- kept, params = linked.inputs[relation.key] do
          io(relation, params, ".facts", linked.types)
        end,
      outputs:
        for relation <- kept, params = linked.outputs[relation.key] do
          io(relation, params, ".csv", linked.types)
        end,
      limits:
        for(relation <- kept, rows = linked.limits[relation.key], do: {relation.name, rows}),
      relations:
        for relation <- kept do
          columns =
            for field <- relation.fields do
              %{name: field.name, type: field.type |> data_type(linked.types) |> printed()}
            end

          %{name: relation.name, columns: columns}
        end
    }
  end

  defp io(relation, params, extension, types) do
    file =
      case List.keyfind(params, "filename", 0) do
        {"filename", file} -> file
        nil -> relation.name <> extension
      end

    columns = Enum.map(relation.fields, &(&1.type |> data_type(types) |> hosted()))
    %{name: relation.name, file: file, columns: columns}
  end

  # ---------------------------------------------------------------------------
  # Linking: one flat program, as FlowLog's assembler builds it
  # ---------------------------------------------------------------------------

  # A relation here is `%{key, name, fields}`: its name as written, and the
  # same in lower case, which is what references are matched on.
  defp linked(%IR.Program{statements: statements}) do
    state = flatten(statements)
    relations = Enum.reverse(state.top) ++ Enum.reverse(state.instantiated)
    declared = declared(relations)

    linked = %{
      relations: relations,
      rules: Enum.map(state.rules, &bound_rule(&1, declared)),
      facts: MapSet.new(state.facts, &bound(&1, declared)),
      inputs: directives(state.inputs, declared, ".input"),
      outputs: directives(state.outputs, declared, ".output"),
      limits: directives(state.limits, declared, ".limitsize"),
      types: state.types
    }

    # Every column's type must resolve, kept or not.
    for relation <- relations, field <- relation.fields, do: data_type(field.type, linked.types)
    linked
  end

  # The program's statements gathered as FlowLog's assembler gathers them:
  # top-level relations, each instance's, and every rule, fact and
  # directive with its references renamed to the flat program's names.
  defp flatten(statements, demand \\ :read) do
    # A demanded relation's rules are read with their guard, here and so
    # by everything that reads a program's names, but for a reader that
    # holds demand itself.
    {statements, guarded} =
      case demand do
        :read -> Herbrand.Pass.Demand.read(statements)
        :declared -> {statements, MapSet.new()}
      end

    indexed = Enum.with_index(statements)

    state = %{
      components:
        for({%IR.Component{} = component, index} <- indexed, into: %{}) do
          {component.name, {component, index}}
        end,
      top: [],
      instantiated: [],
      rules: [],
      facts: [],
      inputs: [],
      outputs: [],
      limits: [],
      refs: [],
      statements: [],
      bindings: [],
      guarded: guarded,
      type_decls:
        for({%IR.TypeDecl{} = decl, index} <- Enum.reverse(indexed), do: {decl, [index], []}),
      types: for(%IR.TypeDecl{name: name, type: type} <- statements, into: %{}, do: {name, type})
    }

    instances = top_instances(statements)

    Enum.reduce(indexed, state, fn
      {%IR.Relation{name: name, fields: fields, mode: mode, library: library} = declared, index},
      state ->
        relation = %{
          key: key(name),
          name: name,
          fields: fields,
          mode: mode,
          library: library,
          shared: declared.shared,
          prefer: declared.prefer,
          inline: declared.inline,
          demand: demand(declared.demand, ""),
          id: [index],
          via: []
        }

        %{state | top: [relation | state.top]}

      {%IR.Init{} = init, index}, state ->
        state
        |> instantiate("", instances, %{}, {init, [index]}, [])
        |> bind(init, [index], [], & &1)

      {%IR.Component{}, _index}, state ->
        state

      {%IR.TypeDecl{}, _index}, state ->
        state

      {%IR.Include{unit: unit}, _index}, _state ->
        raise ArgumentError,
              "the program still includes #{inspect(unit)}; names resolve over a whole program"

      {statement, index}, state ->
        reference(state, statement, {[index], []}, & &1)
    end)
  end

  defp top_instances(statements),
    do: for(%IR.Init{name: name} <- statements, into: %{}, do: {key(name), name})

  # A rule, fact or directive, its relation references rewritten by
  # `resolve` to the names they have in the flat program. Each reference
  # is also kept under the statement's id, as spelled and as resolved.
  defp reference(state, statement, {id, via}, resolve) do
    state = %{state | statements: [{statement, id, via, resolve} | state.statements]}
    references(state, statement, id, resolve)
  rescue
    error in Error -> reraise %{error | id: error.id || id}, __STACKTRACE__
  end

  defp references(state, %IR.Rule{heads: heads, body: body} = rule, id, resolve) do
    # An aggregate in a head's argument reads relations too.
    body =
      for {_how, relation} <- IR.body_references(body) ++ IR.head_references(heads),
          do: {relation, resolve.(relation)}

    heads = Enum.map(heads, &{&1.relation, resolve.(&1.relation)})

    {rules, facts} = folded(rule, resolve)
    refer(%{state | rules: rules ++ state.rules, facts: facts ++ state.facts}, id, heads ++ body)
  end

  defp references(state, %IR.Fact{relation: relation}, id, resolve) do
    resolved = resolve.(relation)
    refer(%{state | facts: [resolved | state.facts]}, id, [{relation, resolved}])
  end

  defp references(state, %IR.Input{relation: relation, params: params}, id, resolve) do
    resolved = resolve.(relation)
    refer(%{state | inputs: [{resolved, params} | state.inputs]}, id, [{relation, resolved}])
  end

  defp references(state, %IR.Output{relation: relation, params: params}, id, resolve) do
    resolved = resolve.(relation)
    refer(%{state | outputs: [{resolved, params} | state.outputs]}, id, [{relation, resolved}])
  end

  defp references(state, %IR.Limit{relation: relation, rows: rows}, id, resolve) do
    resolved = resolve.(relation)
    refer(%{state | limits: [{resolved, rows} | state.limits]}, id, [{relation, resolved}])
  end

  # The rules FlowLog makes of one written rule, each as the relation it
  # derives and those it reads: one for each head and alternative, less
  # those a comparison of constants makes impossible. FlowLog drops such
  # a rule before it prunes, so an output all of whose rules are dropped
  # has nothing behind it and is dropped too, with whatever only those
  # rules read. A rule with nothing left to test is a fact of its
  # relation. `Herbrand.Check.Normal` makes FlowLog's rewrites.
  defp folded(%IR.Rule{} = rule, resolve) do
    rule
    |> unnamed()
    |> Normal.expand()
    |> Enum.reduce({[], []}, fn normal, {rules, facts} ->
      verdict =
        case Normal.substitute(normal) do
          {:ok, substituted} -> Normal.fold(substituted)
          # A rule the checker refuses: what it reads is what it names.
          {:error, _fault} -> :keep
        end

      case verdict do
        :drop ->
          {rules, facts}

        :fact ->
          {rules, [resolve.(normal.relation) | facts]}

        _keep_or_no_rows ->
          read = normal.body |> read() |> Enum.map(resolve)
          {[%{heads: [resolve.(normal.relation)], body: read} | rules], facts}
      end
    end)
  end

  # A rule with each atom's arguments as a list. The rewrites read which
  # variables an atom binds and what a comparison compares, and never
  # which column an argument stands in, so arguments named by field are
  # given in the order they are written.
  defp unnamed(%IR.Atom{args: args} = atom), do: %{atom | args: args |> IR.values() |> unnamed()}

  defp unnamed(%struct{} = node),
    do:
      struct(
        struct,
        node |> Map.from_struct() |> Map.new(fn {key, part} -> {key, unnamed(part)} end)
      )

  defp unnamed(list) when is_list(list), do: Enum.map(list, &unnamed/1)
  defp unnamed(leaf), do: leaf

  # Every relation a rewritten body reads, an aggregate's included.
  defp read(body) do
    Enum.flat_map(body, fn
      {:atom, _sign, relation, _args, _path} -> [relation]
      {:aggregate, _var, _op, _target, inner, _path} -> read(inner)
      {:compare, _op, _left, _right, _path} -> []
    end)
  end

  defp refer(state, id, references) do
    refs =
      Enum.reduce(references, state.refs, fn {spelled, resolved}, refs ->
        [{id, spelled, key(resolved)} | refs]
      end)

    %{state | refs: refs}
  end

  # One instance: the instances its component makes first, then its own
  # relations, then its rules, facts and directives.
  defp instantiate(state, parent_prefix, enclosing_instances, enclosing_relations, made, making) do
    {init, init_id} = made
    prefix = qualify(parent_prefix, init.name)
    members = members_of(state.components, init, init_id)
    body = Enum.map(members, &elem(&1, 0))
    {making, via} = making(making)

    if init.component in making do
      raise Error,
        kind: :circular_instantiation,
        name: init.component,
        id: init_id,
        message: "component `#{init.component}` instantiates itself (as `#{prefix}`)"
    end

    via = via ++ [init_id]

    scope = %{
      prefix: prefix,
      instance: init.name,
      relations: for(%IR.Relation{name: name} <- body, into: MapSet.new(), do: key(name)),
      types: for(%IR.TypeDecl{name: name} <- body, into: MapSet.new(), do: name),
      instances: for(%IR.Init{name: name} <- body, into: %{}, do: {key(name), name}),
      enclosing_instances: enclosing_instances,
      enclosing_relations: enclosing_relations
    }

    inner_instances =
      Enum.reduce(scope.instances, enclosing_instances, fn {key, name}, acc ->
        Map.put(acc, key, qualify(prefix, name))
      end)

    inner_relations =
      for %IR.Relation{name: name} <- body, reduce: enclosing_relations do
        acc -> Map.put(acc, key(name), qualify(prefix, name))
      end

    state =
      for {%IR.Init{}, _id} = nested <- members, reduce: state do
        state ->
          making = {[init.component | making], via}
          instantiate(state, prefix, inner_instances, inner_relations, nested, making)
      end

    state =
      for {%IR.TypeDecl{name: name, type: type} = decl, id} <- members, reduce: state do
        state ->
          # A sealed type's makers are relations of the component's
          # scope, as its rules' are.
          scoped = %{
            decl
            | name: qualify(prefix, name),
              type: scoped_type(type, scope),
              made_by: decl.made_by && Enum.map(decl.made_by, &scoped_relation(&1, scope))
          }

          %{
            state
            | types: Map.put(state.types, scoped.name, scoped.type),
              type_decls: [{scoped, id, via} | state.type_decls]
          }
      end

    state =
      for {%IR.Relation{name: name, fields: fields, mode: mode, library: library} = declared, id} <-
            members,
          reduce: state do
        state ->
          name = qualify(prefix, name)
          fields = Enum.map(fields, &%{&1 | type: scoped_column(&1.type, scope)})

          relation = %{
            key: key(name),
            name: name,
            fields: fields,
            mode: mode,
            library: library,
            # Only a top-level relation is shared between programs.
            shared: false,
            prefer: declared.prefer,
            inline: declared.inline,
            demand: demand(declared.demand, prefix),
            id: id,
            via: via
          }

          %{state | instantiated: [relation | state.instantiated]}
      end

    Enum.reduce(members, state, fn
      {%IR.Relation{}, _id}, state ->
        state

      {%IR.TypeDecl{}, _id}, state ->
        state

      {%IR.Init{} = nested, id}, state ->
        bind(state, nested, id, via, &scoped_relation(&1, scope))

      {%IR.Component{}, _id}, state ->
        state

      # A cast names a type of the component's scope, as a column does.
      {statement, id}, state ->
        statement = retype(statement, &scoped_type(&1, scope))
        reference(state, statement, {id, via}, &scoped_relation(&1, scope))
    end)
  end

  # A statement with the type of every cast in it rewritten by `fun`.
  defp retype(%IR.Rule{heads: heads, body: body} = rule, fun) do
    %{
      rule
      | heads: Enum.map(heads, &retype_atom(&1, fun)),
        body: Enum.map(body, &retype_literal(&1, fun))
    }
  end

  defp retype(%IR.Fact{args: args} = fact, fun), do: %{fact | args: retype_args(args, fun)}

  defp retype(%struct{} = directive, _fun) when struct in [IR.Input, IR.Output, IR.Limit],
    do: directive

  defp retype_atom(%IR.Atom{args: args} = atom, fun), do: %{atom | args: retype_args(args, fun)}

  defp retype_args({:named, named}, fun),
    do: {:named, for({field, value} <- named, do: {field, retype_expr(value, fun)})}

  defp retype_args(args, fun), do: Enum.map(args, &retype_expr(&1, fun))

  defp retype_literal(%IR.Atom{} = atom, fun), do: retype_atom(atom, fun)

  defp retype_literal(%IR.Not{literal: literal} = negation, fun),
    do: %{negation | literal: retype_literal(literal, fun)}

  defp retype_literal(%IR.Or{alternatives: alternatives} = disjunction, fun) do
    alternatives = Enum.map(alternatives, fn all -> Enum.map(all, &retype_literal(&1, fun)) end)
    %{disjunction | alternatives: alternatives}
  end

  defp retype_literal(%{left: left, right: right} = literal, fun),
    do: %{literal | left: retype_expr(left, fun), right: retype_expr(right, fun)}

  defp retype_expr(%IR.Cast{expr: inner, type: type} = cast, fun),
    do: %{cast | expr: retype_expr(inner, fun), type: fun.(type)}

  defp retype_expr(%IR.Aggregate{target: target, body: body} = aggregate, fun) do
    %{
      aggregate
      | target: target && retype_expr(target, fun),
        body: Enum.map(body, &retype_literal(&1, fun))
    }
  end

  defp retype_expr(expr, fun), do: IR.map_parts(expr, &retype_expr(&1, fun))

  # What an instance's bindings mean: a rule for each, among the
  # statements of the scope the instance is made in, at the instance.
  defp bind(state, %IR.Init{bindings: []}, _id, _via, _resolve), do: state

  defp bind(state, %IR.Init{} = init, id, via, resolve) do
    made =
      for {{member, relation}, at} <- Enum.with_index(init.bindings) do
        %{
          instance: init.name,
          component: init.component,
          member: member,
          relation: relation,
          # The names the two have in the flat program.
          bound: resolve.(init.name <> "." <> member),
          to: resolve.(relation),
          id: id ++ [{:bind, at}],
          via: via,
          # The instances a statement of the component is made through.
          inside: via ++ [id]
        }
      end

    state = %{state | bindings: Enum.reverse(made) ++ state.bindings}

    init
    |> binding_rules(members_of(state.components, init, id))
    |> Enum.reduce(state, fn {rule, at}, state ->
      reference(state, rule, {id ++ [{:bind, at}], via}, resolve)
    end)
  rescue
    error in Error -> reraise %{error | id: error.id || id}, __STACKTRACE__
  end

  @doc """
  The rules an instance's bindings stand for, each with its binding's
  place among them: `walk.edge(from, to) :- calls(from, to)` for `edge:
  calls`, a variable for each column the component's `members` declare
  for the relation, named as the column is. A binding of a member the component does not
  declare stands for no rule (`Herbrand.Check`, `H140`).
  """
  @spec binding_rules(IR.Init.t(), [{IR.statement(), IR.id()}]) ::
          [{IR.Rule.t(), non_neg_integer()}]
  def binding_rules(%IR.Init{name: instance, bindings: bindings}, members) do
    columns =
      for {%IR.Relation{name: name, fields: fields}, _id} <- members,
          into: %{},
          do: {key(name), Enum.map(fields, & &1.name)}

    for {{member, relation}, at} <- Enum.with_index(bindings),
        names = columns[key(member)] do
      vars = Enum.map(names, &%IR.Var{name: &1})

      rule = %IR.Rule{
        heads: [%IR.Atom{relation: instance <> "." <> member, args: vars}],
        body: [%IR.Atom{relation: relation, args: vars}]
      }

      {rule, at}
    end
  end

  @doc """
  Every component's statements as an instance of it holds them, each
  with its id (its parent's first), by the component's name: what
  `binding_rules/2` reads a member's columns from.
  """
  @spec component_members(IR.Program.t()) :: %{String.t() => [{IR.statement(), IR.id()}]}
  def component_members(%IR.Program{statements: statements}) do
    components =
      for {%IR.Component{} = component, index} <- Enum.with_index(statements), into: %{} do
        {component.name, {component, index}}
      end

    for {name, _component} <- components, into: %{} do
      {name, body(components, name, [])}
    end
  end

  defp members_of(components, init, init_id) do
    body(components, init.component, [])
  rescue
    error in Error -> reraise %{error | id: init_id}, __STACKTRACE__
  end

  # The components being made around an instance, and the instances
  # (their `Herbrand.IR.Init` ids, outermost first) it is made through.
  defp making([]), do: {[], []}
  defp making({components, via}), do: {components, via}

  # A component's statements, each with its id: its parent's, then its own.
  defp body(components, name, chain) do
    if name in chain do
      raise Error,
        kind: :circular_inheritance,
        name: name,
        message:
          "component `#{name}` inherits itself: #{Enum.join(Enum.reverse([name | chain]), " : ")}"
    end

    case components do
      %{^name => {%IR.Component{parent: nil, body: body}, index}} ->
        members(body, index)

      %{^name => {%IR.Component{parent: parent, body: body}, index}} ->
        body(components, parent, [name | chain]) ++ members(body, index)

      _ ->
        raise Error,
          kind: :unknown_component,
          name: name,
          message: "no component is named `#{name}`"
    end
  end

  defp members(body, index) do
    for {statement, member} <- Enum.with_index(body), do: {statement, [index, member]}
  end

  defp scoped_relation(name, scope) do
    case String.split(name, ".", parts: 2) do
      [head, rest] ->
        cond do
          spelled = scope.instances[key(head)] ->
            "#{scope.prefix}.#{spelled}.#{rest}"

          prefix = scope.enclosing_instances[key(head)] ->
            "#{prefix}.#{rest}"

          true ->
            raise Error,
              kind: :unresolved_instance,
              name: name,
              message:
                "`#{name}` is read inside `#{scope.prefix}`, where no instance is named `#{head}`"
        end

      [bare] ->
        cond do
          MapSet.member?(scope.relations, key(bare)) -> qualify(scope.prefix, bare)
          qualified = scope.enclosing_relations[key(bare)] -> qualified
          true -> bare
        end
    end
  end

  defp scoped_column({lattice, type}, scope) when lattice in [:min, :max, :witness],
    do: {lattice, scoped_type(type, scope)}

  defp scoped_column(type, scope), do: scoped_type(type, scope)

  defp scoped_type({:tuple, fields}, scope),
    do: {:tuple, for({name, type} <- fields, do: {name, scoped_type(type, scope)})}

  defp scoped_type({:named, name}, scope) do
    case String.split(name, ".", parts: 2) do
      [head, rest] ->
        cond do
          spelled = scope.instances[key(head)] -> {:named, "#{scope.prefix}.#{spelled}.#{rest}"}
          prefix = scope.enclosing_instances[key(head)] -> {:named, "#{prefix}.#{rest}"}
          key(head) == key(scope.instance) -> {:named, "#{scope.prefix}.#{rest}"}
          true -> {:named, name}
        end

      [bare] ->
        if MapSet.member?(scope.types, bare),
          do: {:named, qualify(scope.prefix, bare)},
          else: {:named, bare}
    end
  end

  defp scoped_type({:union, constructors}, scope) do
    {:union,
     for {name, fields} <- constructors do
       {name, for({field, type} <- fields, do: {field, scoped_type(type, scope)})}
     end}
  end

  defp scoped_type({:list, element, max}, scope), do: {:list, scoped_type(element, scope), max}
  defp scoped_type(primitive, _scope) when is_atom(primitive), do: primitive

  # A demand relation is one of the scope that declares the relation.
  defp demand(nil, _prefix), do: nil

  defp demand({relation, columns}, prefix),
    do: %{relation: qualify(prefix, relation), spelled: relation, columns: columns}

  defp qualify("", name), do: name
  defp qualify(prefix, name), do: prefix <> "." <> name

  defp declared(relations) do
    Enum.reduce(relations, %{}, fn relation, declared ->
      if Map.has_key?(declared, relation.key) do
        raise Error,
          kind: :duplicate_relation,
          name: relation.name,
          message: "relation `#{relation.name}` is declared twice"
      end

      Map.put(declared, relation.key, relation)
    end)
  end

  defp bound_rule(%{heads: heads, body: body}, declared),
    do: %{
      heads: Enum.map(heads, &bound(&1, declared)),
      body: Enum.map(body, &bound(&1, declared))
    }

  defp bound(name, declared) do
    key = key(name)

    if not Map.has_key?(declared, key) do
      raise Error,
        kind: :undeclared_relation,
        name: name,
        message: "relation `#{name}` is used and never declared"
    end

    key
  end

  defp directives(entries, declared, directive) do
    Enum.reduce(entries, %{}, fn {name, value}, acc ->
      key = bound(name, declared)

      if Map.has_key?(acc, key) do
        raise Error,
          kind: :duplicate_directive,
          name: name,
          message: "relation `#{name}` has two `#{directive}` directives"
      end

      Map.put(acc, key, value)
    end)
  end

  # ---------------------------------------------------------------------------
  # Types
  # ---------------------------------------------------------------------------

  # A column's type with every name resolved: a primitive or a tuple of
  # them. A lattice column holds values of the type it merges.
  defp data_type({lattice, type}, types) when lattice in [:min, :max, :witness],
    do: data_type(type, types)

  defp data_type(type, types), do: data_type(type, types, [])

  defp data_type({:tuple, fields}, types, seen),
    do: {:tuple, for({_name, type} <- fields, do: data_type(type, types, seen))}

  defp data_type({:named, name}, types, seen) do
    cond do
      name in seen ->
        raise Error,
          kind: :recursive_type,
          name: name,
          message: "type `#{name}` is defined by itself"

      type = types[name] ->
        data_type(type, types, [name | seen])

      true ->
        raise Error, kind: :unknown_type, name: name, message: "no type is named `#{name}`"
    end
  end

  # An engine holds a union value or a list as an id
  # (`Herbrand.Pass.Constructors`).
  defp data_type({:union, _constructors}, _types, _seen), do: :uint64
  defp data_type({:list, _element, _max}, _types, _seen), do: :uint64
  defp data_type(primitive, _types, _seen) when is_atom(primitive), do: primitive

  # A type as FlowLog prints it.
  defp printed({:tuple, types}), do: "(" <> Enum.map_join(types, ", ", &printed/1) <> ")"
  defp printed(:symbol), do: "string"
  defp printed(primitive), do: Atom.to_string(primitive)

  # A type as a FlowLog engine's host names it in a manifest.
  defp hosted(:int32), do: "number"
  defp hosted(:symbol), do: "symbol"
  defp hosted({:tuple, _} = tuple), do: printed(tuple)
  defp hosted(primitive), do: Atom.to_string(primitive)

  # ---------------------------------------------------------------------------
  # Pruning: what an output depends on
  # ---------------------------------------------------------------------------

  # The relations FlowLog keeps. An output with no rule, fact or input
  # behind it is empty and dropped, unless a kept rule reads it.
  defp needed(linked) do
    deriving =
      linked.rules
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn {rule, index}, acc ->
        Enum.reduce(rule.heads, acc, fn head, acc ->
          Map.update(acc, head, [index], &[index | &1])
        end)
      end)

    seeds =
      for {output, _params} <- linked.outputs,
          Map.has_key?(deriving, output) or MapSet.member?(linked.facts, output) or
            Map.has_key?(linked.inputs, output),
          do: output

    # One graph of both: a relation reads the rules that derive it, and
    # a rule the relations of its body.
    edges =
      for {rule, index} <- Enum.with_index(linked.rules),
          into:
            Map.new(deriving, fn {head, indexes} -> {head, Enum.map(indexes, &{:rule, &1})} end),
          do: {{:rule, index}, rule.body}

    for {relation, true} <- Herbrand.Graph.reachable(seeds, edges),
        is_binary(relation),
        into: MapSet.new(),
        do: relation
  end
end
