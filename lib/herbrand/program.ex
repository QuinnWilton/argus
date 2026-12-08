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
          | :type_parameter_missing
          | :type_parameter_unknown
          | :type_parameter_outside

  @type t :: %__MODULE__{
          kind: kind(),
          name: String.t(),
          message: String.t(),
          id: Herbrand.IR.id() | nil
        }
end

defmodule Herbrand.Program do
  @moduledoc """
  A program: rule modules linked from an entry module, and what is asked
  of one as a whole.

  What is asked of a whole program is answered here by name: the
  program with its components instantiated and every relation reference
  bound to a declaration (`instantiate/1`, `declarations/1`,
  `resolution/1`), its manifest (`manifest/1`,
  `Herbrand.Program.Manifest`), and the program with rows given to its
  inputs (`given/2`).

  Resolution follows FlowLog's, so that the manifest computed from it is
  the one the engine works to:

    * names are matched without regard to case;
    * an instance's relations are named `instance.relation`, nested
      instances `outer.inner.relation`;
    * inside a component a bare name is the component's own relation if it
      declares one (shadowing a global of that name), else a relation of an
      enclosing instance, else a global; a dotted name starts at an
      instance made in the component, else at an enclosing or top-level
      instance;
    * a child component's statements follow its parent's.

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
      linked from, named in full: an alias is not expanded, and the
      program module does not depend on its rules at compile time
      ("What a program module holds");
    * `:name` — what to call the program in reports (default: the
      module's last part, in snake case);
    * `:interface` — whether the program must be one an incremental
      engine can host (default `true`; see `Herbrand.Check`);
    * `:complete` — whether every relation the program reads must be
      derived in it or given to it (default `true`; see `Herbrand.Check`);
    * `:lints` — the project's own checks of the program
      (`Herbrand.Lint`), as modules named in full (default none).

  The module answers `__herbrand_program__/0` with these as a map.

  ## What a program module holds

  These options, and nothing of the rules. The program is linked from
  its rule modules each time it is asked for: `link/1`, `lower/2`,
  `check/1`, `Herbrand.check/2`, `Herbrand.solve/3` and
  `Herbrand.FlowLog.prepare/2` all read the rule modules the VM holds
  when they are called. So a rule edited and compiled again (`mix
  compile`, `recompile` in a shell, a code reloader in a running
  server) is the rule the next call solves, with no build of the
  program module in between: nothing in it could be out of date.

  It follows that the program module's own identity says nothing of
  its rules. `MyApp.Reachability.module_info(:md5)` is the digest of
  the module's code, which is these options: it moves when `entry:` or
  `complete:` does, and stands through every edit of every rule. What
  moves with the rules is `digest/1`.

  ## A program's identity

  `digest/1` names the program a module links to: one digest over
  every statement of every rule module the entry reaches. A host that
  keeps what a solve answered keeps it by this digest and by the rows
  it gave, and solves again when either moves:

      {:ok, digest} = Herbrand.Program.digest(MyApp.Reachability)
      key = {digest, :erlang.phash2(inputs)}

  The digest is of the linked program as data (`Herbrand.IR`), so it
  moves with whatever is written in a statement, in any module the
  program links, and with nothing else:

    * it moves when a rule, a fact, a declaration (a relation's
      columns and options, a type, a component, an instance), an
      `input`, an `output` or a `limit` is added, taken out or
      changed; when a constant changes, written where it stands or
      read from a module attribute; when a variable is renamed; and
      when statements, or the modules an entry includes, change
      their order;
    * it stands when a module is compiled again unchanged, and
      through an edit that changes no statement: a comment, a blank
      line, a statement on another line than it was, a `@doc` or a
      `@moduledoc`, a module that no include reaches;
    * it says nothing of the program module's options, of the rows a
      solve is given, or of Herbrand itself. A release of Herbrand
      that changes `Herbrand.IR`, and a new major release of
      Erlang/OTP, may each move every digest once, which costs a host
      one solve.

  A rule module's own digest (`__herbrand__(:digest)`,
  `Herbrand.Link.digests/1`) is another thing: it also covers the line
  each statement is on and the module's documentation, since it is
  what a build compares to know whether a program's diagnostics still
  stand where they were found.

  A program is checked as written. An engine that does not hold every
  feature the program uses (a preference, witness columns) is given it
  lowered: `lower/2`, which runs the passes of `Herbrand.Pass` the
  engine needs.
  """

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Diagnostic.Codes
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Program.Error
  alias Herbrand.Program.Flat
  alias Herbrand.Program.Given
  alias Herbrand.Program.Manifest

  @typedoc "What a program module declares."
  @type declaration :: %{
          entry: module(),
          name: String.t(),
          interface: boolean(),
          complete: boolean(),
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
    case Herbrand.Vocabulary.unknown_options(:program, opts) do
      [] ->
        :ok

      unknown ->
        known = for option <- Herbrand.Vocabulary.options(:program), do: "`#{option.name}:`"
        {last, rest} = List.pop_at(known, -1)

        raise CompileError,
          file: env.file,
          line: env.line,
          description:
            "a program's options are #{Enum.join(rest, ", ")} and #{last}, " <>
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
    complete = Keyword.get(opts, :complete, true)

    if not is_binary(name) or not is_boolean(interface) or not is_boolean(complete) do
      raise CompileError,
        file: env.file,
        line: env.line,
        description: "`name:` takes a string, and `interface:` and `complete:` a boolean each"
    end

    declaration =
      Macro.escape(%{
        entry: entry,
        name: name,
        interface: interface,
        complete: complete,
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

  @typedoc """
  A linked program's identity (`digest/1`): a SHA-256 digest, as 64
  hexadecimal digits in lower case.
  """
  @type digest :: String.t()

  @doc """
  The identity of the program `program` links to: a digest of every
  statement of every rule module it links, and of nothing else
  ("A program's identity" above says what moves it and what does not).
  It is what to key a kept answer by, beside the rows the solve was
  given.

  `program` is a program module, a rule module (the program linked
  from it), rule modules linked already, or a whole program built as
  data. Each names one program and is answered one digest: a program
  module's is its entry's, and a linked program's is its program's.

      Herbrand.Program.digest(MyApp.Reachability)
      #=> {:ok, "5f1c…"}

  The digest is computed from the rule modules as the VM holds them
  when it is asked, as a solve reads them, so the two never disagree
  about which rules are meant. Modules that do not link are the
  linker's error.
  """
  @spec digest(Herbrand.program()) :: {:ok, digest()} | {:error, Link.Error.t()}
  def digest(%IR.Program{} = program) do
    # Sorted map keys, so that a struct's fields are written in one
    # order whatever built the map.
    encoded = :erlang.term_to_binary(program, [:deterministic, minor_version: 2])
    {:ok, Base.encode16(:crypto.hash(:sha256, encoded), case: :lower)}
  end

  def digest(%Link.Linked{program: program}), do: digest(program)

  def digest(module) when is_atom(module) do
    entry = if program?(module), do: module.__herbrand_program__().entry, else: module
    with {:ok, linked} <- Link.trace(entry), do: digest(linked)
  end

  @doc """
  The program a program module declares, linked and lowered for an
  engine (`Herbrand.Pass.lower/2`): what `Herbrand.FlowLog.Emit` writes
  for FlowLog, each statement still with the module it was written in.
  The program is checked as it declares itself (`interface:`,
  `complete:`), since a pass is given a program the checker accepts: one
  that does not link is the linker's error, and one the checker refuses
  is its diagnostics.
  """
  @spec lower(module(), Herbrand.Pass.engine()) ::
          {:ok, Herbrand.Lowered.t()} | {:error, Link.Error.t() | [Diagnostic.t()]}
  def lower(module, engine) when is_atom(module) and is_atom(engine) do
    %{interface: interface, complete: complete} = declared!(module)

    with {:ok, linked} <- link(module),
         {:ok, elaborated} <-
           Check.elaborate(linked, interface: interface, complete: complete, of: :all),
         do: {:ok, Herbrand.Pass.lower(elaborated, engine)}
  end

  @doc """
  Every fault of the program a program module declares: the fault that
  kept it from linking, or what `Herbrand.check/2` finds in the
  linked program, and then, when that is no error, what each of the
  program's lints finds in it (`c:Herbrand.Lint.program/1`).
  """
  @spec check(module()) :: [Diagnostic.t()]
  def check(module) when is_atom(module) do
    %{interface: interface, complete: complete, lints: lints} = declaration = declared!(module)

    missing_lints(module, lints) ++
      case link(module) do
        {:ok, linked} ->
          # Every module's: the build that reads these says whose each is
          # (`Herbrand.Check.project/1`, the `:herbrand` compiler).
          found = Check.diagnostics(linked, interface: interface, complete: complete, of: :all)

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
          code: Codes.code(:lint_unloadable),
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
  level, as an error (`H1401`) at each declaration after the first, in
  the order of the modules' names, with the first as a label.

  The linker refuses a name declared twice in one program. Two modules
  that no program includes together are never linked together, so
  nothing else sees them give one name two meanings, or two shapes: a
  reader would have to know which file a rule is in to know what its
  atoms say, and a module that later includes both would not link. A
  component's members are its instances' and are not counted, and
  neither is a relation its module keeps private, whose name no other
  module shares; names are compared as relations are referred to,
  whatever their case.
  """
  @spec declared_twice([module()]) :: [Diagnostic.t()]
  def declared_twice(modules) when is_list(modules) do
    declared =
      for module <- Enum.sort(Enum.uniq(modules)),
          Herbrand.Rules.rules?(module),
          spans = module.__herbrand__(:spans),
          # A private relation's name is its module's own: two modules
          # may each keep one of a name, and a program that links both
          # holds two relations.
          {%IR.Relation{name: name, private: false}, index} <-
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
        code: Codes.code(:project_duplicate_relation),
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
  defdelegate declarations(program), to: Flat

  @typedoc """
  A relation reference: the id of the statement that holds it (an
  instance's binding is at its `Herbrand.IR.Init`'s id and
  `{:bind, at}`), the reference as spelled, and the key
  (`Herbrand.Name.key/1`) of the relation it names in the flat program
  (`walk.reaches` for an instance's, the bare name for a top-level
  one's).
  """
  @type named :: {IR.id(), String.t(), String.t()}

  @doc """
  `declarations/1`'s answer, and every reference the program makes
  (`t:named/0`), a component's statement once for each instance it
  is made in. It raises as `declarations/1` does.
  """
  @spec resolution(IR.Program.t()) ::
          {%{IR.id() => %{String.t() => resolved()}}, [named()]}
  defdelegate resolution(program), to: Flat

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

  Every rule and fact is as its author wrote it, and a relation says
  its demand. `statements` holds the rules, facts and directives
  together, in the order they are written, and `rules`, `facts`,
  `inputs`, `outputs` and `limits` each kind of them.
  """
  @type instantiated :: %{
          relations: [declared()],
          types: [{IR.TypeDecl.t(), origin()}],
          rules: [{IR.Rule.t(), origin()}],
          facts: [{IR.Fact.t(), origin()}],
          inputs: [{IR.Input.t(), origin()}],
          outputs: [{IR.Output.t(), origin()}],
          limits: [{IR.Limit.t(), origin()}],
          statements: [{IR.statement(), origin()}],
          bindings: [binding()]
        }

  @typedoc """
  A program instantiated and read with its demands
  (`Herbrand.Pass.Demand.read/1`): a rule or a fact of a demanded
  relation with its guard written after its body, a fact as the rule
  that makes it. `unguarded` holds the rules that derive a demanded
  relation and could not be read so: a rule of several heads whose
  guards differ, and the rule a binding of an instance stands for.
  """
  @type read :: %{
          relations: [declared()],
          types: [{IR.TypeDecl.t(), origin()}],
          rules: [{IR.Rule.t(), origin()}],
          facts: [{IR.Fact.t(), origin()}],
          inputs: [{IR.Input.t(), origin()}],
          outputs: [{IR.Output.t(), origin()}],
          limits: [{IR.Limit.t(), origin()}],
          statements: [{IR.statement(), origin()}],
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

  The rules are as their authors wrote them and each relation says
  its demand. `Herbrand.Pass.Demand.read/1` reads the answer with each
  demanded relation's guard written into its rules, which is how the
  checker and whoever asks what a solve keeps read a program.
  """
  @spec instantiate(IR.Program.t()) :: instantiated()
  defdelegate instantiate(program), to: Flat

  @doc """
  The program with no component and no instance in it, and for each of
  its statements the index of the top-level statement of `program` it
  was made from: every relation and type under the name it has in the
  flat program (`walk.reaches`), every rule, fact and directive of the
  top level and of each instance, and each binding of an instance as
  the rule it stands for. A program that holds no component and no
  instance is itself.

  It is what the checker elaborates (`Herbrand.Elaborated`), so every
  reader after the checker reads this program and none reads a
  component. Raises `Herbrand.Program.Error` as `instantiate/1` does.
  """
  @spec flat(IR.Program.t()) :: {IR.Program.t(), [non_neg_integer()]}
  def flat(%IR.Program{} = program), do: Flat.program(program, Flat.instantiate(program))

  @doc false
  defdelegate rename(statement, resolve), to: Flat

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

      input skipped(name: symbol)

      {:ok, given} = Herbrand.Program.given(program, %{skipped: [["init"], ["terminate"]]})

  A row is a list with a value for each column, as
  `Herbrand.Reference.solve/3` takes it: text for a `symbol` (or a
  subtype of it), an integer for a number, a boolean, a float, a tuple
  that starts with a constructor's name for a union's value
  (`{:mfa, "Mod", "name", 1}`), a list for a list's, and a tuple of the
  fields' values for a record's. A relation given no rows holds none.

  Answers `{:error, {:bad_input, message}}` for rows that are none of
  an input's, as `Herbrand.FlowLog.inputs/2` does and in the words
  `Herbrand.solve/3` refuses the same rows in: rows that are no list, a
  row with a column too many or too few, and a term that is no value of
  its column's type (a number outside the type's width, a string that
  is no member of a closed type), each by its input, row and column. So
  are a name that is no input the program declares outside its
  components, a relation given twice under names that differ only in
  case, and a value no fact holds: a list longer than its type's
  `max:`, an infinity and the NaN.
  """
  @spec given(IR.Program.t(), %{optional(atom() | String.t()) => [[term()]]}) ::
          {:ok, IR.Program.t()} | {:error, {:bad_input, String.t()}}
  defdelegate given(program, rows), to: Given

  @doc "The program's manifest, or why its names do not resolve."
  @spec manifest(IR.Program.t()) :: {:ok, Manifest.t()} | {:error, Error.t()}
  defdelegate manifest(program), to: Manifest, as: :build

  @doc "The program's manifest (`manifest/1`), raising `Herbrand.Program.Error`."
  @spec manifest!(IR.Program.t()) :: Manifest.t()
  defdelegate manifest!(program), to: Manifest, as: :build!
end
