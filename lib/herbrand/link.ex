defmodule Herbrand.Link.Error do
  @moduledoc """
  Rule modules that do not link into a program: what kind of fault, where
  (the module, and its file and line when the fault has a place), the
  relation at fault as spelled, and a message that says all of it.

  For a name that was not found (a relation, or a field of one), `name`
  is the name as spelled and `candidates` the names it could have been,
  from which a report can suggest the nearest. `detail` is the message
  without its place.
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
          | :unresolved

  @type t :: %__MODULE__{
          kind: kind(),
          module: module(),
          file: Path.t() | nil,
          line: pos_integer() | nil,
          relation: String.t() | nil,
          message: String.t(),
          name: String.t() | nil,
          detail: String.t() | nil,
          candidates: [String.t()]
        }
end

defmodule Herbrand.Link.Origins do
  @moduledoc """
  Where each statement of a linked program was written: the side table
  that keeps `Herbrand.IR` free of positions.

  A linked program's top-level statement `[index]` came from one
  statement of one rule module. A node below it (a component's member, a
  rule's head or body literal) is at the same path below that statement,
  so the module's own span table answers for it. The table here holds
  plain data, copied from the modules as the program was linked.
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
    {module, [local]} = elem(statements, index)
    %{file: file, spans: spans} = Map.fetch!(modules, module)

    case nearest(spans, [local | rest]) do
      nil -> nil
      line -> %{module: module, file: file, line: line, until: until(spans, line)}
    end
  end

  def place(%__MODULE__{}, _id), do: nil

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
  and gave an `input` (`Herbrand.Link`). `moved` holds the shared
  declarations the program derives, each of which the linker put where
  the program derives it: by its index, the module it is written in
  there and the index of the statement of that module it is written
  before (`Herbrand.FlowLog.Emit.files/2`).

  `Herbrand.Link.Linked.new/1` wraps a program that came from elsewhere
  (a file read by `Herbrand.Dl.Parser`), which has no origins.
  """

  alias Herbrand.IR
  alias Herbrand.Link.Origins

  @enforce_keys [:program]
  defstruct [:program, entry: nil, origins: nil, modules: %{}, computed: [], moved: %{}]

  @type t :: %__MODULE__{
          program: IR.Program.t(),
          entry: module() | nil,
          origins: Origins.t() | nil,
          modules: %{module() => binary()},
          computed: [String.t()],
          moved: %{non_neg_integer() => {module(), non_neg_integer()}}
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
  declaring `relation r(...), mode: :mutable` and `input r` would link
  to. A rule that says `extends_input: true` adds rows to an input, and
  does not make the program the relation's deriver.

  The `input` the linker adds is written where the relation is declared:
  its place (`Herbrand.Link.Origins`) is the declaration's.

  In the program that derives a shared relation, its declaration is
  put where the program derives it, as a module that declared the
  relation for itself would have it: just before the first top-level
  fact or rule that derives it, when the module that statement is in
  includes the declaring module; else before the `include` that brings
  that statement in, in the nearest includer that does. So a module of
  rules that knows the relation is shared holds its declaration beside
  them, and a fragment that derives a relation its includer declares
  stays a fragment, with the declaration before its include.

  FlowLog lists a program's inputs and outputs in the order they are
  declared, so where a declaration stands is part of the program's
  plan: this way a relation's place among the outputs of the program
  that derives it is decided by that program's rules, and its place
  among the inputs of a program that reads it by the module that
  declares it, and neither moves the other. A relation derived only
  inside components stays where it is declared. The declaration's
  place for a diagnostic is still where it was written.

  ## What is checked

  An atom must name a declared relation. By field, it names only fields
  the relation has. By position, it gives every field, and the relation
  has at most three columns: a wider atom read by position says nothing of
  which column is which. A rule's head and a fact give every field. A
  fact's arguments by position are a row of a table, and may be as wide
  as the relation.
  """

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
    {entries, done} = splice(entry, [], [], %{})
    entries = instantiated(entries)
    statements = Enum.map(entries, &elem(&1, 0))
    origins = entries |> Enum.map(&elem(&1, 1)) |> List.to_tuple()
    chains = Enum.map(entries, &elem(&1, 2))

    declarations =
      try do
        Program.declarations(%IR.Program{statements: statements})
      rescue
        error in Program.Error ->
          reraise Error,
                  [
                    kind: :unresolved,
                    module: entry,
                    relation: error.name,
                    message: "#{inspect(entry)} does not link: #{error.message}"
                  ],
                  __STACKTRACE__
      end

    ctx = %{declarations: declarations, origins: origins, statements: statements}

    lowered =
      statements
      |> Enum.with_index()
      |> Enum.map(fn {statement, index} -> lower(statement, [index], ctx) end)

    modules = Map.keys(done)
    {lowered, origins, computed, moved} = shared(lowered, origins, chains, entry)

    %Linked{
      program: %IR.Program{statements: lowered},
      entry: entry,
      computed: computed,
      moved: moved,
      origins: %Origins{
        statements: origins,
        modules:
          for module <- modules, into: %{} do
            {module, %{file: module.__herbrand__(:file), spans: module.__herbrand__(:spans)}}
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

  # The statements of `module` and of what it includes, each with where it
  # was written and the includes it was reached through, the nearest
  # first: `{statement, {module, id}, [{includer, index}]}`.
  defp splice(module, stack, chain, done) do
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
              {entries, done} =
                splice(included, [module | stack], [{module, index} | chain], done)

              {Enum.reverse(entries, acc), done}
          end

        {statement, index}, {acc, done} ->
          {[{statement, {module, [index]}, chain} | acc], done}
      end)

    {Enum.reverse(entries), done}
  end

  # ---------------------------------------------------------------------------
  # Components nothing instantiates
  # ---------------------------------------------------------------------------

  defp instantiated(entries) do
    components =
      for {%IR.Component{name: name} = component, _origin, _chain} <- entries,
          into: %{},
          do: {name, component}

    made = for {%IR.Init{component: name}, _origin, _chain} <- entries, do: name
    used = used(made, components, %{})

    Enum.filter(entries, fn
      {%IR.Component{name: name}, _origin, _chain} -> is_map_key(used, name)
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
  # Shared relations: an input, or declared where first derived
  # ---------------------------------------------------------------------------

  # The statements with each shared relation nothing derives made an
  # input (`mutable`, an `input` after it) and each one something
  # derives put where the program derives it; the origins in that order
  # (an added `input` has its relation's); the names of the relations
  # made inputs; and where each moved declaration is written, by its
  # index.
  defp shared(statements, origins, chains, entry) do
    if Enum.any?(statements, &match?(%IR.Relation{shared: true}, &1)) do
      derived = derived(statements, entry)
      given = for %IR.Input{relation: name} <- statements, into: MapSet.new(), do: key(name)
      first = first_derivations(statements)
      at = %{origins: origins, chains: List.to_tuple(chains)}

      # Each statement with what is written after it, or `nil` for one
      # that is moved: those are gathered by the index they go before.
      {entries, {before, computed}} =
        statements
        |> Enum.zip(Tuple.to_list(origins))
        |> Enum.with_index()
        |> Enum.map_reduce({%{}, []}, fn
          {{%IR.Relation{shared: true, name: name} = relation, origin}, _index},
          {before, computed} ->
            cond do
              MapSet.member?(derived, key(name)) ->
                case Map.fetch(first, key(name)) do
                  {:ok, deriving} ->
                    {index, place} = derivation_site(deriving, elem(origin, 0), at)
                    moved = {relation, origin, place}
                    {nil, {Map.update(before, index, [moved], &(&1 ++ [moved])), computed}}

                  # Derived only inside components: where it is declared.
                  :error ->
                    {{{relation, origin}, []}, {before, computed}}
                end

              # The module marks it itself: only the mode is the linker's.
              MapSet.member?(given, key(name)) ->
                {{{%{relation | mode: :mutable}, origin}, []}, {before, [name | computed]}}

              true ->
                input = {%IR.Input{relation: name}, origin}
                {{{%{relation | mode: :mutable}, origin}, [input]}, {before, [name | computed]}}
            end

          {entry, _index}, acc ->
            {{entry, []}, acc}
        end)

      placed =
        entries
        |> Enum.with_index()
        |> Enum.flat_map(fn {entry, index} ->
          moved =
            for {relation, origin, place} <- Map.get(before, index, []),
                do: {relation, origin, place}

          case entry do
            nil -> moved
            {entry, after_it} -> moved ++ [entry | after_it]
          end
        end)

      moved =
        for {{_relation, _origin, place}, index} <- Enum.with_index(placed),
            into: %{},
            do: {index, place}

      {statements, origins} =
        placed |> Enum.map(&{elem(&1, 0), elem(&1, 1)}) |> Enum.unzip()

      {statements, List.to_tuple(origins), Enum.reverse(computed), moved}
    else
      {statements, origins, [], %{}}
    end
  end

  # Where the declaration of a relation `declaring` declares goes, for
  # the statement at `deriving` that first derives it: the index of the
  # statement it is put before, and the module and statement of that
  # module it is written before. That is the deriving statement itself
  # when its module includes `declaring`, else the include that brought
  # the statement in, in the nearest includer that does; the entry
  # module's include, at the last, since the entry reaches every module.
  defp derivation_site(deriving, declaring, at) do
    {module, [local]} = elem(at.origins, deriving)
    chain = elem(at.chains, deriving)

    if reaches?(module, declaring) do
      {deriving, {module, local}}
    else
      {{includer, include}, through} =
        chain
        |> Enum.with_index()
        |> Enum.find(List.last(Enum.with_index(chain)), fn {{includer, _include}, _depth} ->
          reaches?(includer, declaring)
        end)

      # The first statement brought in through that include: the chain of
      # each one that was ends as this one's does from there on.
      suffix = Enum.drop(chain, through)

      first =
        Enum.find(0..(tuple_size(at.chains) - 1)//1, fn index ->
          List.starts_with?(Enum.reverse(elem(at.chains, index)), Enum.reverse(suffix))
        end)

      {first, {includer, include}}
    end
  end

  # Whether `module` is `target` or includes it, directly or not.
  defp reaches?(module, target), do: reaches?([module], target, %{})

  defp reaches?([], _target, _seen), do: false
  defp reaches?([target | _rest], target, _seen), do: true

  defp reaches?([module | rest], target, seen) when is_map_key(seen, module),
    do: reaches?(rest, target, seen)

  defp reaches?([module | rest], target, seen),
    do: reaches?(module.__herbrand__(:includes) ++ rest, target, Map.put(seen, module, true))

  # The index of the first top-level fact or rule that derives each
  # relation, by the relation's key.
  defp first_derivations(statements) do
    statements
    |> Enum.with_index()
    |> Enum.reduce(%{}, fn
      {%IR.Fact{relation: name}, index}, first ->
        Map.put_new(first, key(name), index)

      {%IR.Rule{heads: heads, extends_input: false}, index}, first ->
        Enum.reduce(heads, first, &Map.put_new(&2, key(&1.relation), index))

      _other, first ->
        first
    end)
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
                    module: entry,
                    relation: error.name,
                    message: "#{inspect(entry)} does not link: #{error.message}"
                  ],
                  __STACKTRACE__
      end

    facts = for {%IR.Fact{relation: name}, _origin} <- flat.facts, do: key(name)

    heads =
      for {%IR.Rule{heads: heads, extends_input: false}, _origin} <- flat.rules,
          %IR.Atom{relation: name} <- heads,
          do: key(name)

    MapSet.new(facts ++ heads)
  end

  # Relations are matched without regard to case, as FlowLog matches them.
  defp key(name), do: String.downcase(name)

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
          {:unknown_relation, relation, declared_names(ctx.statements)},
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
    message = "#{place[:file]}:#{place[:line]}: #{detail} (in #{inspect(module)})"

    struct!(
      Error,
      [kind: kind, relation: relation, name: relation, detail: detail, message: message] ++ place
    )
  end

  # Every relation a program declares, as declared: at the top level, and
  # by a component for its instances.
  defp declared_names(statements) do
    Enum.flat_map(statements, fn
      %IR.Relation{name: name} -> [name]
      %IR.Component{body: body} -> for %IR.Relation{name: name} <- body, do: name
      _other -> []
    end)
  end

  # The module, file and line of a node: the literal's own line when the
  # module kept one, else its statement's.
  defp place(module, id, path \\ []) do
    spans = module.__herbrand__(:spans)
    [module: module, file: module.__herbrand__(:file), line: spans[id ++ path] || spans[id]]
  end
end
