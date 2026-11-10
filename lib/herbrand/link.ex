defmodule Herbrand.Link.Error do
  @moduledoc """
  Rule modules that do not link into a program: what kind of fault, where
  (the module, and its file and line when the fault has a place), the
  relation at fault as spelled, and a message that says all of it.
  """

  defexception [:kind, :module, :file, :line, :relation, :message]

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
          message: String.t()
        }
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
       becoming a wildcard.

  The result holds no include and no named argument, so
  `Herbrand.FlowLog.Emit` can write it.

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
  def link!(entry) when is_atom(entry) do
    {entries, _done} = splice(entry, [], %{})
    entries = instantiated(entries)
    statements = Enum.map(entries, &elem(&1, 0))
    origins = entries |> Enum.map(&elem(&1, 1)) |> List.to_tuple()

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

    statements =
      statements
      |> Enum.with_index()
      |> Enum.map(fn {statement, index} ->
        lower(statement, [index], %{declarations: declarations, origins: origins})
      end)

    %IR.Program{statements: statements}
  end

  # ---------------------------------------------------------------------------
  # Includes
  # ---------------------------------------------------------------------------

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
          :unknown_field,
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
          :unknown_relation,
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

  @spec fail(Error.kind(), String.t(), {IR.id(), list()}, map(), String.t()) :: no_return()
  defp fail(kind, relation, {[index | members], path}, ctx, message) do
    {module, [local]} = elem(ctx.origins, index)
    place = place(module, [local | members], path)
    message = "#{place[:file]}:#{place[:line]}: #{message} (in #{inspect(module)})"
    raise Error, [kind: kind, relation: relation, message: message] ++ place
  end

  # The module, file and line of a node: the literal's own line when the
  # module kept one, else its statement's.
  defp place(module, id, path \\ []) do
    spans = module.__herbrand__(:spans)
    [module: module, file: module.__herbrand__(:file), line: spans[id ++ path] || spans[id]]
  end
end
