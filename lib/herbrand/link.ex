defmodule Herbrand.Link.Error do
  @moduledoc """
  Rule modules that do not link into a program: what kind of fault, where
  (the module, and its file and line when the fault has a place), the
  relation at fault as spelled, and a message that says all of it.

  For a name that was not found (a relation, or a field of one), `name`
  is the name as spelled and `candidates` the names it could have been,
  from which a report can suggest the nearest. `detail` is the message
  without its place. For modules that link and do not hold together as
  one program (`:unresolved`), `cause` is what stopped them
  (`t:Herbrand.Program.Error.kind/0`).
  """

  defexception [
    :kind,
    :module,
    :file,
    :line,
    :relation,
    :message,
    :name,
    :detail,
    :cause,
    candidates: []
  ]

  @type kind ::
          :not_rules
          | :circular_include
          | :unknown_relation
          | :ambiguous_relation
          | :unknown_field
          | :arity
          | :positional_too_wide
          | :incomplete
          | :private_relation
          | :unresolved
          | :stale

  @type t :: %__MODULE__{
          kind: kind(),
          module: module(),
          file: Path.t() | nil,
          line: pos_integer() | nil,
          relation: String.t() | nil,
          message: String.t(),
          name: String.t() | nil,
          detail: String.t() | nil,
          cause: Herbrand.Program.Error.kind() | nil,
          candidates: [String.t()]
        }
end

defmodule Herbrand.Link.Origins do
  @moduledoc """
  Where each statement of a linked program was written: the side table
  that keeps `Herbrand.IR` free of positions, and what a linked, an
  elaborated and a lowered program each carry as `origins`
  (`Herbrand.Link.Linked`, `Herbrand.Elaborated`, `Herbrand.Lowered`).

  A linked program's top-level statement `[index]` came from one
  statement of one rule module. A node below it (a component's member, a
  rule's head or body literal) is at the same path below that statement,
  so the module's own span table answers for it. The table here holds
  plain data, copied from the modules as the program was linked.

  `place/2` is how it is read. Its fields are the table's own layout: a
  caller that wants the module a statement was written in asks
  `place/2`, or `Herbrand.Lint.written_in/2` for a lint.
  """

  alias Herbrand.IR

  @enforce_keys [:statements, :modules]
  defstruct [:statements, :modules]

  @typedoc "A node's place: its module, the module's file, and the line the node starts on."
  @type place :: %{
          module: module(),
          file: Path.t(),
          line: pos_integer(),
          until: pos_integer() | nil
        }

  @type t :: %__MODULE__{
          statements: tuple(),
          modules: %{module() => %{file: Path.t(), spans: %{IR.id() => pos_integer()}}}
        }

  @doc """
  The place of the node at `id` in the linked program: the node's own
  line when its module kept one, else the nearest enclosing node's.
  `until` is the last line before the module's next recorded node, which
  bounds where the node's text can be, or `nil` when it is the last.
  """
  @spec place(t(), IR.id()) :: place() | nil
  def place(%__MODULE__{statements: statements, modules: modules}, [index | rest])
      when is_integer(index) and index >= 0 and index < tuple_size(statements) do
    with {module, [local]} <- elem(statements, index),
         %{file: file, spans: spans} = Map.fetch!(modules, module),
         line when line != nil <- nearest(spans, [local | rest]) do
      %{module: module, file: file, line: line, until: until(spans, line)}
    end
  end

  def place(%__MODULE__{}, _id), do: nil

  @doc """
  The origins of a program made from the one these are of: `sources`
  holds, for each of its statements, the index of the statement it was
  made from. A statement made from one these say nothing of (a
  statement added to a linked program after it was linked) has no
  place.
  """
  @spec select(t(), [non_neg_integer()]) :: t()
  def select(%__MODULE__{statements: statements} = origins, sources) do
    selected =
      Enum.map(sources, fn index ->
        if index < tuple_size(statements), do: elem(statements, index)
      end)

    %{origins | statements: List.to_tuple(selected)}
  end

  defp nearest(spans, id) do
    case spans do
      %{^id => line} -> line
      _ when length(id) > 1 -> nearest(spans, Enum.drop(id, -1))
      _ -> nil
    end
  end

  defp until(spans, line) do
    case for({_id, other} <- spans, other > line, do: other) do
      [] -> nil
      later -> Enum.min(later) - 1
    end
  end
end

defmodule Herbrand.Link.Linked do
  @moduledoc """
  A linked program with what a checker and a build need beside it: the
  entry module, where each statement was written
  (`Herbrand.Link.Origins`), and the digest of every rule module that
  went into it, by module.

  `computed` names the shared relations this program reads as inputs:
  the ones nothing in it derives, which the linker declared `mutable`
  and gave an `input` (`Herbrand.Link`).

  `Herbrand.Link.Linked.new/1` wraps a program that came from elsewhere
  (a file read by `Herbrand.Dl.Parser`), which has no origins.
  """

  alias Herbrand.IR
  alias Herbrand.Link.Origins

  @enforce_keys [:program]
  defstruct [:program, entry: nil, origins: nil, modules: %{}, computed: []]

  @type t :: %__MODULE__{
          program: IR.Program.t(),
          entry: module() | nil,
          origins: Origins.t() | nil,
          modules: %{module() => binary()},
          computed: [String.t()]
        }

  @doc "A whole program with no record of where it was written."
  @spec new(IR.Program.t()) :: t()
  def new(%IR.Program{} = program), do: %__MODULE__{program: program}
end

defmodule Herbrand.Link do
  @moduledoc """
  Joins rule modules (`Herbrand.Rules`) into one whole program.

  From an entry module:

    1. each `include` is replaced by the included module's statements,
       depth first; a module reached a second time is skipped, and a module
       that includes itself, directly or not, is an error;
    2. a component no instance is made of, itself or through one that
       inherits or instantiates it, is left out: it adds nothing to the
       program, and what it reads need not be declared there, so its
       named arguments could not be placed;
    3. every atom and fact is resolved to its relation's declaration with
       FlowLog's scoping (`Herbrand.Program.declarations/1`), and named
       arguments are put at their fields' positions, a field left out
       becoming a wildcard;
    4. every shared relation (`shared: true`) the program does not
       derive becomes an input of it.

  A relation declared `private: true` is its module's: in the linked
  program it is named with its module (`private_name/2`), as an
  instance's relation is named with its instance, and every statement
  of the module that names it names it so. A module that includes
  another can therefore declare a relation of any name the other keeps
  private, and a statement of another module that names the private
  relation does not link (`H0110`).

  Inside a component of the module a bare name is the private relation
  unless the component, or one it inherits, declares a member of that
  name: the module's own text decides, and not which instance the
  component is later made in.

  The result holds no include and no named argument, so
  `Herbrand.FlowLog.Emit` can write it.

  ## Computed inputs

  A shared relation is declared once, in a module the program that
  derives it and the programs that read it all include. Which of the two
  a program is, is read off the program: one in which a fact is stated
  of the relation, or a rule derives it (at the top level or in an
  instance of a component), derives it, and the declaration stands as
  written. In any other program the declaration is made `mutable` and an
  `input` of the relation follows it, so the program is the one a module
  declaring `input r(...)` would link
  to. A rule that says `derives_input: true` adds rows to an input, and
  does not make the program the relation's deriver.

  The `input` the linker adds is written where the relation is declared:
  its place (`Herbrand.Link.Origins`) is the declaration's.

  A shared relation is declared where its module is included, in the
  program that derives it as in one that reads it. FlowLog lists a
  program's inputs and outputs in the order they are declared, so a
  module of shared relations gives every program that includes it the
  same order of them; nothing a program computes depends on that order.

  ## What is checked

  An atom must name a declared relation. By field, it names only fields
  the relation has. By position, it gives every field, and the relation
  has at most three columns: a wider atom read by position says nothing of
  which column is which. A rule's head and a fact give every field. A
  fact's arguments by position are a row of a table, and may be as wide
  as the relation.
  """

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR
  alias Herbrand.Link.Error
  alias Herbrand.Link.Linked
  alias Herbrand.Link.Origins
  alias Herbrand.Program

  # The widest relation an atom may read by position.
  @positional_columns 3

  @doc "The program `entry` and the modules it includes make, or why they make none."
  @spec link(module()) :: {:ok, IR.Program.t()} | {:error, Error.t()}
  def link(entry) when is_atom(entry) do
    {:ok, link!(entry)}
  rescue
    error in Error -> {:error, error}
  end

  @doc "The linked program (`link/1`), raising `Herbrand.Link.Error`."
  @spec link!(module()) :: IR.Program.t()
  def link!(entry) when is_atom(entry), do: trace!(entry).program

  @doc """
  The program `entry` and the modules it includes make, with where each
  of its statements was written and each module's digest, or why they
  make none.
  """
  @spec trace(module()) :: {:ok, Linked.t()} | {:error, Error.t()}
  def trace(entry) when is_atom(entry) do
    {:ok, trace!(entry)}
  rescue
    error in Error -> {:error, error}
  end

  @doc "The linked program and its origins (`trace/1`), raising `Herbrand.Link.Error`."
  @spec trace!(module()) :: Linked.t()
  def trace!(entry) when is_atom(entry) do
    {entries, done} = splice(entry, [], %{})
    {entries, private} = entries |> instantiated() |> qualified()
    statements = Enum.map(entries, &elem(&1, 0))
    origins = entries |> Enum.map(&elem(&1, 1)) |> List.to_tuple()

    {declarations, references} =
      try do
        Program.resolution(%IR.Program{statements: statements})
      rescue
        error in Program.Error ->
          reraise Error, unresolved(error, entry, entries), __STACKTRACE__
      end

    ctx = %{
      declarations: declarations,
      origins: origins,
      statements: statements,
      private: private
    }

    foreign!(references, ctx)

    lowered =
      statements
      |> Enum.with_index()
      |> Enum.map(fn {statement, index} -> lower(statement, [index], ctx) end)

    private!(references, ctx)

    modules = Map.keys(done)
    {lowered, origins, computed} = shared(lowered, origins, entry)

    %Linked{
      program: %IR.Program{statements: lowered},
      entry: entry,
      computed: computed,
      origins: %Origins{
        statements: origins,
        modules:
          for module <- modules, into: %{} do
            {module, %{file: file(module), spans: module.__herbrand__(:spans)}}
          end
      },
      modules: for(module <- modules, into: %{}, do: {module, module.__herbrand__(:digest)})
    }
  end

  @doc """
  The rule modules `entry` reaches through its includes, itself first,
  each with its digest, or why they do not link. Nothing is spliced or
  resolved: this is what a build compares to know a program is unchanged.
  """
  @spec digests(module()) :: {:ok, %{module() => binary()}} | {:error, Error.t()}
  def digests(entry) when is_atom(entry) do
    {:ok, reach([entry], %{})}
  rescue
    error in Error -> {:error, error}
  end

  defp reach([], seen), do: seen
  defp reach([module | rest], seen) when is_map_key(seen, module), do: reach(rest, seen)

  defp reach([module | rest], seen) do
    if not Herbrand.Rules.rules?(module) do
      raise Error,
        kind: :not_rules,
        module: module,
        message: "#{inspect(module)} is not a rule module (it does not `use Herbrand.Rules`)"
    end

    seen = Map.put(seen, module, module.__herbrand__(:digest))
    reach(module.__herbrand__(:includes) ++ rest, seen)
  end

  # ---------------------------------------------------------------------------
  # Includes
  # ---------------------------------------------------------------------------

  # A program whose names do not resolve, as a link error. A relation
  # declared twice says where: the two declarations are often in two
  # modules, one of them a library's that the entry includes whole, and
  # the name alone says neither.
  defp unresolved(%Program.Error{kind: :duplicate_relation, name: name} = error, entry, entries) do
    sites =
      for {%IR.Relation{name: declared}, {module, id}} <- entries,
          key(declared) == key(name) do
        %{module: module, file: file(module), line: module.__herbrand__(:spans)[id]}
      end

    case sites do
      [_, _ | _] ->
        # Reported at the declaration the entry's author can change: the
        # entry's own, or else the last one linked.
        at = Enum.find(sites, List.last(sites), &(&1.module == entry))

        places =
          Enum.map_join(sites, " and ", fn site ->
            "in #{inspect(site.module)} (#{site.file}:#{site.line})"
          end)

        detail =
          "relation `#{name}` is declared twice: #{places}. A program has one relation " <>
            "of a name its modules offer: rename the one in a module of your own, or, " <>
            "where only its own module names it, declare it `private: true`, which makes " <>
            "the name the module's own"

        [
          kind: :unresolved,
          cause: :duplicate_relation,
          module: entry,
          relation: name,
          file: at.file,
          line: at.line,
          detail: detail,
          message: "#{inspect(entry)} does not link: #{detail}"
        ]

      # Declared twice inside a component, which has one place.
      _elsewhere ->
        unplaced(error, entry)
    end
  end

  defp unresolved(%Program.Error{} = error, entry, _entries), do: unplaced(error, entry)

  defp unplaced(%Program.Error{} = error, entry) do
    [
      kind: :unresolved,
      cause: error.kind,
      module: entry,
      relation: error.name,
      detail: error.message,
      message: "#{inspect(entry)} does not link: #{error.message}"
    ]
  end

  # The IR's structs as a module's statements hold them, or `nil` for a
  # module compiled before a rule module kept them.
  defp shape(module) do
    module.__herbrand__(:shape)
  rescue
    FunctionClauseError -> nil
  end

  # A module compiled against another IR than the one loaded: its
  # statements are that IR's structs, and the first pass to read a field
  # they lack would raise a `KeyError` that names neither the module nor
  # what to do.
  defp stale(module) do
    recompile =
      case Application.get_application(module) do
        nil ->
          "`mix compile --force`"

        app ->
          "`mix compile --force` in its project, `mix deps.compile #{app} --force` where it is a dependency"
      end

    detail =
      "#{inspect(module)} was compiled against another build of Herbrand than the one " <>
        "loaded, so its rules are held as that build's IR: its build is stale. " <>
        "Recompile it: #{recompile}"

    file = file(module)

    [kind: :stale, module: module, file: file, line: 1, detail: detail] ++
      [message: "#{file}: #{detail}"]
  end

  # A rule module's source file as it is found from the working
  # directory.
  #
  # A module records its file relative to the directory it was compiled
  # from (`__herbrand__(:file)`), which for a dependency is the
  # dependency's own: read from the project that depends on it, `lib/x.ex`
  # would name no file, or an unrelated file of the project's. Where the
  # module still says where it was compiled from, and the file is there,
  # this is that file from here (`deps/shared/lib/x.ex`); otherwise it is
  # the file as recorded.
  @doc false
  @spec file(module()) :: Path.t()
  def file(module) when is_atom(module) do
    recorded = module.__herbrand__(:file)

    with source when is_list(source) <- module.module_info(:compile)[:source],
         source = List.to_string(source),
         true <- String.ends_with?(source, recorded),
         true <- File.regular?(source) do
      Path.relative_to_cwd(source)
    else
      _not_found -> recorded
    end
  end

  # The statements of `module` and of what it includes, each with where it
  # was written: `{statement, {module, id}}`.
  defp splice(module, stack, done) do
    if not Herbrand.Rules.rules?(module) do
      message =
        case stack do
          [] ->
            "#{inspect(module)} is not a rule module (it does not `use Herbrand.Rules`)"

          [includer | _] ->
            "#{inspect(includer)} includes #{inspect(module)}, which is not a rule module"
        end

      raise Error, kind: :not_rules, module: List.first(stack, module), message: message
    end

    if shape(module) != IR.shape(), do: raise(Error, stale(module))
    %IR.Program{statements: statements} = module.__herbrand__(:ir)

    {entries, done} =
      statements
      |> Enum.with_index()
      |> Enum.reduce({[], Map.put(done, module, true)}, fn
        {%IR.Include{unit: included}, index}, {acc, done} ->
          cond do
            included == module or included in stack ->
              chain =
                Enum.map_join(Enum.reverse([included, module | stack]), " includes ", &inspect/1)

              raise Error,
                    [kind: :circular_include, message: "this include is circular: #{chain}"] ++
                      place(module, [index])

            is_map_key(done, included) ->
              {acc, done}

            true ->
              {entries, done} = splice(included, [module | stack], done)
              {Enum.reverse(entries, acc), done}
          end

        {statement, index}, {acc, done} ->
          {[{statement, {module, [index]}} | acc], done}
      end)

    {Enum.reverse(entries), done}
  end

  # ---------------------------------------------------------------------------
  # Components nothing instantiates
  # ---------------------------------------------------------------------------

  defp instantiated(entries) do
    components =
      for {%IR.Component{name: name} = component, _origin} <- entries,
          into: %{},
          do: {name, component}

    made = for {%IR.Init{component: name}, _origin} <- entries, do: name
    used = used(made, components, %{})

    Enum.filter(entries, fn
      {%IR.Component{name: name}, _origin} -> is_map_key(used, name)
      _other -> true
    end)
  end

  # A component in use brings the one it inherits and those it instantiates.
  defp used([], _components, used), do: used

  defp used([name | rest], components, used) when is_map_key(used, name),
    do: used(rest, components, used)

  defp used([name | rest], components, used) do
    more =
      case components do
        %{^name => %IR.Component{parent: parent, body: body}} ->
          List.wrap(parent) ++ for(%IR.Init{component: inner} <- body, do: inner)

        # An unknown component is the resolver's to report.
        _ ->
          []
      end

    used(more ++ rest, components, Map.put(used, name, true))
  end

  # ---------------------------------------------------------------------------
  # Private relations: named with their module
  # ---------------------------------------------------------------------------

  @doc """
  The name a relation `module` declares `private: true` has in a linked
  program: the module's name in snake case, a dot, and the relation's
  (`my_app_rules_reach.frontier`). It is the name a solve's answer and
  an engine's files have for it; a rule names the relation as its
  module declares it.

      iex> Herbrand.Link.private_name(MyApp.Rules.Reach, "frontier")
      "my_app_rules_reach.frontier"
  """
  @spec private_name(module(), String.t()) :: String.t()
  def private_name(module, name) when is_atom(module) and is_binary(name),
    do: private_scope(module) <> "." <> name

  defp private_scope(module) do
    module
    |> Atom.to_string()
    |> String.replace_prefix("Elixir.", "")
    |> Macro.underscore()
    |> String.replace(~r/[^a-z0-9_]/, "_")
  end

  @doc """
  The rule module that keeps the relation `name` of a program private,
  with the name the module declares it by, or `nil` for a name that is
  no private relation's: `private_name/2` read back.

  `name` is a relation's name as the program has it: as a solve's
  answer, an engine's files and a diagnostic of the linked program
  name it. The program is one linked from rule modules, or checked
  from one (`Herbrand.Link.Linked`, `Herbrand.Elaborated`): the module
  is found among the modules the program was linked from, so a program
  built as data, which has none, keeps no relation private.

      {:ok, linked} = Herbrand.Link.trace(MyApp.Rules.Reach)
      Herbrand.Link.private_relation(linked, "my_app_rules_reach.frontier")
      #=> {MyApp.Rules.Reach, "frontier"}
      Herbrand.Link.private_relation(linked, "reaches")
      #=> nil
  """
  @spec private_relation(Linked.t() | Herbrand.Elaborated.t(), String.t()) ::
          {module(), String.t()} | nil
  def private_relation(%struct{modules: modules}, name)
      when struct in [Linked, Herbrand.Elaborated] and is_binary(name) do
    # A private relation is declared at the top level, so its own name
    # holds no dot: everything before the last one is its module's.
    case :binary.matches(name, ".") do
      [] ->
        nil

      dots ->
        {at, 1} = List.last(dots)
        scope = binary_part(name, 0, at)
        module = Enum.find(Map.keys(modules), &(private_scope(&1) == scope))
        if module, do: {module, binary_part(name, at + 1, byte_size(name) - at - 1)}
    end
  end

  @doc """
  A relation of a program by the name its rule module wrote: a private
  relation's without its module (`frontier` for
  `my_app_rules_reach.frontier`), and any other name as it is, an
  instance's relation among them (`walk.reaches`).

  What a reader of a solve's answer, or of a linked program's
  relations, shows an author and compares with the rules' own text.
  Two modules may each keep a relation of one name, so the name alone
  does not say which is meant: `private_relation/2` answers the module
  with it.
  """
  @spec written_name(Linked.t() | Herbrand.Elaborated.t(), String.t()) :: String.t()
  def written_name(program, name) when is_binary(name) do
    case private_relation(program, name) do
      {_module, written} -> written
      nil -> name
    end
  end

  # The entries with each private relation, and each mention of it in
  # its own module, under the name it has in the program; and what was
  # renamed, by module: each private relation's key with its name.
  defp qualified(entries) do
    private =
      for {%IR.Relation{private: true, name: name}, {module, _id}} <- entries, reduce: %{} do
        private ->
          Map.update(
            private,
            module,
            %{key(name) => private_name(module, name)},
            &Map.put(&1, key(name), private_name(module, name))
          )
      end

    if private == %{} do
      {entries, private}
    else
      components =
        for {%IR.Component{name: name} = component, _origin} <- entries,
            into: %{},
            do: {name, component}

      entries =
        for {statement, {module, _id} = origin} <- entries do
          case private do
            %{^module => own} -> {own(statement, own, components), origin}
            _none -> {statement, origin}
          end
        end

      {entries, private}
    end
  end

  # A statement of a module with its mentions of the module's private
  # relations renamed: a bare name that is one of them.
  defp own(%IR.Relation{name: name, demand: demand} = relation, own, _components) do
    relation = %{relation | demand: demand && {renamed(elem(demand, 0), own), elem(demand, 1)}}
    if relation.private, do: %{relation | name: renamed(name, own)}, else: relation
  end

  defp own(%IR.Component{body: body} = component, own, components) do
    # A member the component declares, or inherits, is the component's
    # under its bare name: the module's relation of that name is not
    # what the component's statements mean by it.
    own = Map.drop(own, members(component, components, []))

    body =
      Enum.map(body, fn
        # A member's demand names a member.
        %IR.Relation{} = member -> member
        %IR.Component{} = nested -> nested
        statement -> own(statement, own, components)
      end)

    %{component | body: body}
  end

  defp own(%IR.Init{bindings: bindings} = init, own, _components) do
    bindings = for {member, relation} <- bindings, do: {member, renamed(relation, own)}
    %{init | bindings: bindings}
  end

  defp own(%IR.TypeDecl{made_by: [_ | _] = makers} = decl, own, _components),
    do: %{decl | made_by: Enum.map(makers, &renamed(&1, own))}

  defp own(%struct{} = statement, own, _components)
       when struct in [IR.Rule, IR.Fact, IR.Input, IR.Output, IR.Limit],
       do: Program.rename(statement, &renamed(&1, own))

  defp own(statement, _own, _components), do: statement

  # A dotted name is an instance's relation, and is never a module's own.
  defp renamed(name, own) do
    if String.contains?(name, "."), do: name, else: Map.get(own, key(name), name)
  end

  # The keys of the relations a component declares or inherits. An
  # unknown or circular parent is the resolver's to report.
  defp members(%IR.Component{name: name, parent: parent, body: body}, components, seen) do
    declared = for %IR.Relation{name: member} <- body, do: key(member)

    inherited =
      case components do
        %{^parent => %IR.Component{} = above} when parent != nil ->
          if parent in seen, do: [], else: members(above, components, [name | seen])

        _none ->
          []
      end

    declared ++ inherited
  end

  # Raises for the first statement, in the program's order, that names a
  # relation no declaration it can see declares and that another module
  # keeps private: the name is taken, by a module that does not share it.
  defp foreign!(
         references,
         %{declarations: declarations, origins: origins, private: private} = ctx
       ) do
    if private != %{} do
      module = fn index -> origins |> elem(index) |> elem(0) end

      foreign =
        for {[index | _] = id, spelled, _resolved} <- references,
            match?(%{^id => %{^spelled => :undeclared}}, declarations),
            {owner, own} <- Enum.sort(private),
            owner != module.(index),
            named = own[key(spelled)],
            do: {id, spelled, owner, named}

      case Enum.sort(foreign) do
        [] ->
          :ok

        [{[index | members], spelled, owner, named} | _] ->
          declared = Enum.find_index(ctx.statements, &match?(%IR.Relation{name: ^named}, &1))
          private_fault!(spelled, {index, members}, {owner, declared}, module.(index), ctx)
      end
    end
  end

  @spec private_fault!(
          String.t(),
          {non_neg_integer(), list()},
          {module(), non_neg_integer()},
          module(),
          map()
        ) :: no_return()
  defp private_fault!(spelled, {index, members}, {owner, declared}, namer, ctx) do
    {^owner, [local]} = elem(ctx.origins, declared)
    line = owner.__herbrand__(:spans)[[local]]

    fail(
      :private_relation,
      spelled,
      {[index | plain(members)], []},
      ctx,
      "`#{spelled}` is private to #{inspect(owner)} (#{file(owner)}:#{line}), and " <>
        "#{inspect(namer)} names it: a relation declared `private: true` is " <>
        "named in its own module alone"
    )
  end

  # Raises for the first statement, in the program's order, that names a
  # private relation of another module than its own by the name it has
  # in the program, which no rule module's text has reason to spell. A
  # reference is read as it resolves.
  defp private!(references, %{statements: statements, origins: origins} = ctx) do
    owners =
      for {%IR.Relation{private: true, name: name}, index} <- Enum.with_index(statements),
          into: %{},
          do: {key(name), index}

    if map_size(owners) > 0 do
      module = fn index -> origins |> elem(index) |> elem(0) end

      foreign =
        for {[index | _] = id, spelled, resolved} <- references,
            declared = owners[resolved],
            module.(declared) != module.(index),
            do: {id, spelled, declared}

      case Enum.sort(foreign) do
        [] ->
          :ok

        [{[index | members], spelled, declared} | _] ->
          {owner, [_local]} = elem(origins, declared)
          spelled = Herbrand.Name.local(spelled)
          private_fault!(spelled, {index, members}, {owner, declared}, module.(index), ctx)
      end
    end
  end

  # A statement's id as a module's span table has it: a binding is at
  # its instance.
  defp plain(members), do: Enum.filter(members, &is_integer/1)

  # ---------------------------------------------------------------------------
  # Shared relations: an input where nothing derives them
  # ---------------------------------------------------------------------------

  # The statements with each shared relation nothing derives made an
  # input (`mutable`, an `input` after it), the origins in that order (an
  # added `input` has its relation's), and the names of the relations
  # made inputs.
  defp shared(statements, origins, entry) do
    if Enum.any?(statements, &match?(%IR.Relation{shared: true}, &1)) do
      derived = derived(statements, entry)
      given = for %IR.Input{relation: name} <- statements, into: MapSet.new(), do: key(name)

      # The keys asked of a demanded relation that is given here are the
      # deriving program's to read: the relation that holds them is kept
      # for it, and is no relation this program left unread.
      unasked =
        for %IR.Relation{shared: true, name: name, demand: {asked, _key}} <- statements,
            not MapSet.member?(derived, key(name)),
            into: MapSet.new(),
            do: key(asked)

      {entries, computed} =
        statements
        |> Enum.zip(Tuple.to_list(origins))
        |> Enum.flat_map_reduce([], fn
          {%IR.Relation{shared: false, name: name} = relation, origin} = entry, computed ->
            if MapSet.member?(unasked, key(name)),
              do: {[{%{relation | library: true}, origin}], computed},
              else: {[entry], computed}

          {%IR.Relation{shared: true, name: name} = relation, origin} = entry, computed ->
            cond do
              MapSet.member?(derived, key(name)) ->
                {[entry], computed}

              # The module marks it itself: only the mode is the linker's.
              # An input has no rule for a demand to guard: the program
              # that derived its rows held them to what was asked.
              MapSet.member?(given, key(name)) ->
                {[{%{relation | mode: :mutable, demand: nil}, origin}], [name | computed]}

              true ->
                input = {%IR.Input{relation: name}, origin}

                {[{%{relation | mode: :mutable, demand: nil}, origin}, input], [name | computed]}
            end

          entry, computed ->
            {[entry], computed}
        end)

      {statements, origins} = Enum.unzip(entries)
      {statements, List.to_tuple(origins), Enum.reverse(computed)}
    else
      {statements, origins, []}
    end
  end

  # The relations the program derives, by key: of a fact, or the head of
  # a rule that does not say it extends an input, at the top level or in
  # any instance of a component (where a bare name may be a global's).
  defp derived(statements, entry) do
    flat =
      try do
        Program.instantiate(%IR.Program{statements: statements})
      rescue
        error in Program.Error ->
          reraise Error,
                  [
                    kind: :unresolved,
                    cause: error.kind,
                    module: entry,
                    relation: error.name,
                    detail: error.message,
                    message: "#{inspect(entry)} does not link: #{error.message}"
                  ],
                  __STACKTRACE__
      end

    facts = for {%IR.Fact{relation: name}, _origin} <- flat.facts, do: key(name)

    heads =
      for {%IR.Rule{heads: heads, derives_input: false}, _origin} <- flat.rules,
          %IR.Atom{relation: name} <- heads,
          do: key(name)

    MapSet.new(facts ++ heads)
  end

  # ---------------------------------------------------------------------------
  # Named arguments to positions
  # ---------------------------------------------------------------------------

  defp lower(%IR.Component{body: body} = component, [index], ctx) do
    body =
      body
      |> Enum.with_index()
      |> Enum.map(fn {member, at} -> lower(member, [index, at], ctx) end)

    %{component | body: body}
  end

  defp lower(%IR.Rule{heads: heads, body: body} = rule, id, ctx) do
    %{
      rule
      | heads:
          heads
          |> Enum.with_index()
          |> Enum.map(fn {head, at} -> atom(head, :head, {id, [{:head, at}]}, ctx) end),
        body: literals(body, {id, []}, ctx)
    }
  end

  defp lower(%IR.Fact{relation: relation, args: args} = fact, id, ctx),
    do: %{fact | args: positions(relation, args, :fact, {id, []}, ctx)}

  defp lower(%struct{relation: relation} = directive, id, ctx)
       when struct in [IR.Input, IR.Output, IR.Limit] do
    _fields = fields(relation, {id, []}, ctx)
    directive
  end

  defp lower(statement, _id, _ctx), do: statement

  defp literals(literals, {id, path}, ctx) do
    literals
    |> Enum.with_index()
    |> Enum.map(fn {literal, at} -> literal(literal, {id, path ++ [{:body, at}]}, ctx) end)
  end

  defp literal(%IR.Atom{} = atom, at, ctx), do: atom(atom, :body, at, ctx)

  defp literal(%IR.Not{literal: %IR.Atom{} = atom} = negation, at, ctx),
    do: %{negation | literal: atom(atom, :body, at, ctx)}

  defp literal(%IR.Not{literal: constraint} = negation, at, ctx),
    do: %{negation | literal: literal(constraint, at, ctx)}

  defp literal(%IR.StringConstraint{left: left, right: right} = constraint, at, ctx),
    do: %{constraint | left: expr(left, at, ctx), right: expr(right, at, ctx)}

  defp literal(%IR.Compare{left: left, right: right} = compare, at, ctx),
    do: %{compare | left: expr(left, at, ctx), right: expr(right, at, ctx)}

  defp literal(%IR.Or{alternatives: alternatives} = disjunction, {id, path}, ctx) do
    alternatives =
      alternatives
      |> Enum.with_index()
      |> Enum.map(fn {alternative, alt} ->
        literals(alternative, {id, path ++ [{:alt, alt}]}, ctx)
      end)

    %{disjunction | alternatives: alternatives}
  end

  # Only an aggregate holds atoms inside a value.
  defp expr(%IR.Aggregate{target: target, body: body} = aggregate, at, ctx) do
    body = Enum.map(body, &literal(&1, at, ctx))
    %{aggregate | target: target && expr(target, at, ctx), body: body}
  end

  defp expr(%IR.BinOp{left: left, right: right} = op, at, ctx),
    do: %{op | left: expr(left, at, ctx), right: expr(right, at, ctx)}

  defp expr(%IR.Call{args: args} = call, at, ctx),
    do: %{call | args: Enum.map(args, &expr(&1, at, ctx))}

  defp expr(%IR.Tuple{elements: elements} = tuple, at, ctx),
    do: %{tuple | elements: Enum.map(elements, &expr(&1, at, ctx))}

  defp expr(%IR.Cast{expr: inner} = cast, at, ctx), do: %{cast | expr: expr(inner, at, ctx)}

  defp expr(%struct{} = term, at, ctx) when struct in [IR.Construct, IR.Cons],
    do: IR.map_parts(term, &expr(&1, at, ctx))

  defp expr(other, _at, _ctx), do: other

  defp atom(%IR.Atom{relation: relation, args: args} = atom, role, at, ctx) do
    args =
      case args do
        {:named, named} ->
          {:named, for({field, value} <- named, do: {field, expr(value, at, ctx)})}

        args ->
          Enum.map(args, &expr(&1, at, ctx))
      end

    %{atom | args: positions(relation, args, role, at, ctx)}
  end

  # The arguments in the relation's column order.
  defp positions(relation, {:named, named}, role, at, ctx) do
    fields = fields(relation, at, ctx)
    names = Enum.map(fields, & &1.name)

    case Enum.find(named, fn {field, _value} -> field not in names end) do
      nil ->
        :ok

      {field, _value} ->
        fail(
          {:unknown_field, field, names},
          relation,
          at,
          ctx,
          "`#{relation}` has no field `#{field}`; its fields are #{listed(names)}"
        )
    end

    given = Map.new(named)
    missing = Enum.reject(names, &is_map_key(given, &1))

    if role != :body and missing != [] do
      what = if role == :head, do: "the head", else: "the fact"

      fail(
        :incomplete,
        relation,
        at,
        ctx,
        "#{what} `#{relation}` leaves out #{listed(missing)}; a rule derives every field, and so does a fact"
      )
    end

    Enum.map(names, &Map.get(given, &1, %IR.Wildcard{}))
  end

  defp positions(relation, args, role, at, ctx) when is_list(args) do
    fields = fields(relation, at, ctx)
    arity = length(fields)

    cond do
      length(args) != arity ->
        fail(
          :arity,
          relation,
          at,
          ctx,
          "`#{relation}` has #{columns(arity)} and is given #{length(args)} by position; a positional atom gives every field"
        )

      arity > @positional_columns and role != :fact ->
        fail(
          :positional_too_wide,
          relation,
          at,
          ctx,
          "`#{relation}` has #{columns(arity)}; name the fields of a relation wider than #{@positional_columns} (#{listed(Enum.map(fields, & &1.name))})"
        )

      true ->
        args
    end
  end

  defp fields(relation, {id, _path} = at, ctx) do
    case ctx.declarations do
      %{^id => %{^relation => {:ok, fields}}} ->
        fields

      %{^id => %{^relation => :ambiguous}} ->
        fail(
          :ambiguous_relation,
          relation,
          at,
          ctx,
          "`#{relation}` names relations of different fields in different instances of this component"
        )

      _undeclared ->
        fail(
          {:unknown_relation, relation, declared_names(ctx, id)},
          relation,
          at,
          ctx,
          "no relation `#{relation}` is declared where this is read"
        )
    end
  end

  defp columns(1), do: "1 column"
  defp columns(count), do: "#{count} columns"

  defp listed(names), do: Enum.map_join(names, ", ", &"`#{&1}`")

  # ---------------------------------------------------------------------------
  # Errors
  # ---------------------------------------------------------------------------

  @spec fail(
          Error.kind() | {Error.kind(), String.t(), [String.t()]},
          String.t(),
          {IR.id(), list()},
          map(),
          String.t()
        ) :: no_return()
  defp fail({kind, name, candidates}, relation, at, ctx, message) do
    raise %{error(kind, relation, at, ctx, message) | name: name, candidates: candidates}
  end

  defp fail(kind, relation, at, ctx, message), do: raise(error(kind, relation, at, ctx, message))

  defp error(kind, relation, {[index | members], path}, ctx, detail) do
    {module, [local]} = elem(ctx.origins, index)
    place = place(module, [local | members], path)

    # A module's own private relation is shown as its text names it.
    {relation, detail} =
      case Enum.find(Map.get(ctx.private, module, %{}), fn {_key, named} -> named == relation end) do
        {_key, named} ->
          shown = Herbrand.Name.local(named)
          {shown, String.replace(detail, "`#{named}`", "`#{shown}`")}

        nil ->
          {relation, detail}
      end

    message = "#{place[:file]}:#{place[:line]}: #{detail} (in #{inspect(module)})"

    struct!(
      Error,
      [kind: kind, relation: relation, name: relation, detail: detail, message: message] ++ place
    )
  end

  # Every relation the statement at `id` could have meant, as its module
  # would name it: those declared at the top level and by a component
  # for its instances, a private one of its own module under the name
  # the module gives it, and no private one of another module.
  defp declared_names(%{statements: statements, origins: origins}, [index | _]) do
    {module, _local} = elem(origins, index)

    statements
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {%IR.Relation{private: true, name: name}, at} ->
        if match?({^module, _local}, elem(origins, at)),
          do: [Herbrand.Name.local(name)],
          else: []

      {%IR.Relation{name: name}, _at} ->
        [name]

      {%IR.Component{body: body}, _at} ->
        for %IR.Relation{name: name} <- body, do: name

      {_other, _at} ->
        []
    end)
  end

  # The module, file and line of a node: the literal's own line when the
  # module kept one, else its statement's.
  defp place(module, id, path \\ []) do
    spans = module.__herbrand__(:spans)
    [module: module, file: file(module), line: spans[id ++ path] || spans[id]]
  end
end
