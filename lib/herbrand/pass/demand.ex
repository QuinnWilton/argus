defmodule Herbrand.Pass.Demand do
  @moduledoc false

  # Writes each demanded relation's guard into the rules that derive it.
  #
  # `relation site_request(func: func_id, site: instr_id), demand:
  # site_demand(func)` says the relation is derived only for the keys
  # `site_demand` holds. It means every rule of the relation read with
  # the demand relation's atom in its body, over the head's values in
  # the named columns (`docs/herbrand/semantics.md`, "Demand"):
  #
  #     rule site_request(f, s), do: call_site(f, s)
  #
  # is the rule
  #
  #     rule site_request(f, s) do
  #       site_demand(f)
  #       call_site(f, s)
  #     end
  #
  # A head's value that is a variable or a constant stands in the atom
  # as it is. Any other (`to_string(p)`, a term, an aggregate) is held
  # in a variable nothing else in the rule names, by an equality after
  # the atom. A fact is a rule with nothing in its body, so a fact of a
  # demanded relation is the rule whose body is the atom alone.
  #
  # That is the definition and the lowering both, as an inline
  # relation's is, so every reader of a program reads it through this
  # module: `lower/1` for an engine, which writes the atom ahead of the
  # body, where an author wrote it by hand and an engine's planner
  # meets it first, and `read/1` for `Herbrand.Program`, and so for the
  # checker, which writes it after the body, where no literal the
  # author wrote changes its place and a fault is still reported at the
  # literal it is in.
  #
  # ## Scope
  #
  # The demand relation is one of the scope the demanded relation is
  # declared in: both at the top level, or both members of one
  # component (its parents' members are its own). The atom is therefore
  # spelled as the head is, with the demand relation's name for the
  # relation's: `walk.asked(k)` for a rule of `walk.reaches`. A rule is
  # read with the atom where its own scope says what its head names: at
  # the top level, in the component that declares the relation, or
  # through instances that scope makes. A component's rule that derives
  # a relation only the scope around its instance declares is not
  # rewritten, since another instance may name another relation, and
  # neither is a rule of several heads whose atoms differ: the checker
  # refuses both (`H173`), and `lower/1`, which is given a program the
  # checker accepts, writes a rule of several heads once for each.
  #
  # A declaration that does not hold together (no such demand relation
  # in the scope, a key column the relation does not have, the wrong
  # number of them) guards nothing here, and is the checker's to report
  # (`H170`, `H171`).

  @behaviour Herbrand.Pass

  alias Herbrand.Check.Normal
  alias Herbrand.IR

  @impl true
  def feature, do: :demand

  @impl true
  def used?(%IR.Program{statements: statements}), do: Enum.any?(statements, &uses?/1)

  defp uses?(%IR.Relation{demand: demand}), do: demand != nil
  defp uses?(%IR.Component{body: body}), do: Enum.any?(body, &uses?/1)
  defp uses?(_other), do: false

  @impl true
  def lower(%IR.Program{statements: statements} = program) do
    if used?(program) do
      scopes = scopes(statements)

      {lowered, sources} =
        statements
        |> Enum.with_index()
        |> Enum.flat_map(fn
          {%IR.Component{name: name, body: body} = component, index} ->
            scope = Map.fetch!(scopes, name)
            members = Enum.flat_map(body, &written(&1, scope, scopes))
            [{%{component | body: members}, index}]

          {statement, index} ->
            Enum.map(written(statement, scopes.top, scopes), &{&1, index})
        end)
        |> Enum.unzip()

      {%IR.Program{statements: lowered}, sources}
    else
      {program, Enum.to_list(0..(length(statements) - 1)//1)}
    end
  end

  @doc """
  The statements as `Herbrand.Program` reads them: each rule and fact
  of a demanded relation with the demand relation's atom after its
  body, every statement in its place, and the ids of those so read. The
  declarations keep their `demand`.
  """
  @spec read([IR.statement()]) :: {[IR.statement()], MapSet.t(IR.id())}
  def read(statements) when is_list(statements) do
    if Enum.any?(statements, &uses?/1) do
      scopes = scopes(statements)

      statements
      |> Enum.with_index()
      |> Enum.map_reduce(MapSet.new(), fn
        {%IR.Component{name: name, body: body} = component, index}, guarded ->
          scope = Map.fetch!(scopes, name)

          {members, guarded} =
            body
            |> Enum.with_index()
            |> Enum.map_reduce(guarded, fn {member, at}, guarded ->
              read(member, [index, at], scope, scopes, guarded)
            end)

          {%{component | body: members}, guarded}

        {statement, index}, guarded ->
          read(statement, [index], scopes.top, scopes, guarded)
      end)
    else
      {statements, MapSet.new()}
    end
  end

  defp read(statement, id, scope, scopes, guarded) do
    case guarded(statement, scope, scopes) do
      {:ok, %IR.Rule{body: body} = rule, literals} ->
        {%{rule | body: body ++ literals}, MapSet.put(guarded, id)}

      _none_or_several ->
        {statement, guarded}
    end
  end

  # A statement as the statements it is lowered to.
  defp written(%IR.Relation{demand: demand} = relation, _scope, _scopes) when demand != nil,
    do: [%{relation | demand: nil}]

  defp written(statement, scope, scopes) do
    case guarded(statement, scope, scopes) do
      {:ok, %IR.Rule{body: body} = rule, literals} ->
        [%{rule | body: literals ++ body}]

      :several ->
        %IR.Rule{heads: heads} = statement
        Enum.flat_map(heads, &written(%{statement | heads: [&1]}, scope, scopes))

      :none ->
        [statement]
    end
  end

  # The rule a statement is read as, less its guard, and the guard's
  # literals; `:several` for a rule whose heads take different guards,
  # and `:none` for a statement that takes none.
  defp guarded(%IR.Rule{heads: heads} = rule, scope, scopes) do
    case heads |> Enum.map(&guard(&1, rule, scope, scopes)) |> Enum.uniq() do
      [nil] -> :none
      [literals] -> {:ok, rule, literals}
      _different -> :several
    end
  end

  # A fact that is not constants is no fact, and is left for the checker
  # to say so.
  defp guarded(%IR.Fact{relation: relation, args: args}, scope, scopes) do
    rule = %IR.Rule{heads: [%IR.Atom{relation: relation, args: args}], body: []}

    with true <- args |> IR.values() |> Enum.all?(&Normal.ground?/1),
         [_ | _] = literals <- guard(hd(rule.heads), rule, scope, scopes) do
      {:ok, rule, literals}
    else
      _other -> :none
    end
  end

  defp guarded(_statement, _scope, _scopes), do: :none

  # The literals that guard one head: the demand relation's atom, and an
  # equality for each of the head's key values that an atom cannot hold.
  defp guard(%IR.Atom{relation: spelled, args: args}, rule, scope, scopes) do
    with {name, %IR.Relation{fields: fields, demand: {_demand, columns}}} <-
           declared(spelled, scope, scopes),
         {:ok, values} <- key(args, fields, columns) do
      {args, {equalities, _taken}} =
        Enum.map_reduce(values, {[], []}, fn value, {equalities, taken} ->
          if simple?(value) do
            {value, {equalities, taken}}
          else
            name = Herbrand.Pass.fresh("demand", rule, taken)
            var = %IR.Var{name: name}
            {var, {[%IR.Compare{op: :eq, left: var, right: value} | equalities], [name | taken]}}
          end
        end)

      [%IR.Atom{relation: name, args: args} | Enum.reverse(equalities)]
    else
      _other -> nil
    end
  end

  defp simple?(%struct{}), do: struct in [IR.Var, IR.Int, IR.Str, IR.Float, IR.Bool]

  # The head's values in the key columns, in the key's order.
  defp key({:named, named}, _fields, columns) do
    values = for column <- columns, {^column, value} <- named, do: value
    if length(values) == length(columns), do: {:ok, values}, else: :error
  end

  defp key(args, fields, columns) when length(args) == length(fields) do
    at = fields |> Enum.with_index() |> Map.new(fn {field, index} -> {field.name, index} end)
    {:ok, Enum.map(columns, &Enum.at(args, Map.fetch!(at, &1)))}
  end

  defp key(_args, _fields, _columns), do: :error

  # The demanded relation a reference names in a scope, with its demand
  # relation spelled as the reference is; `nil` for a reference to a
  # relation with no demand, or to one this scope does not say.
  defp declared(spelled, scope, scopes) do
    case String.split(spelled, ".", parts: 2) do
      [bare] ->
        with %IR.Relation{demand: {demand, _columns}} = relation <- scope.relations[key(bare)],
             true <- sound?(relation, scope) do
          {demand, relation}
        else
          _other -> nil
        end

      [instance, rest] ->
        with component when component != nil <- scope.instances[key(instance)],
             %{} = made <- scopes[component],
             {name, relation} <- declared(rest, made, scopes) do
          {instance <> "." <> name, relation}
        else
          _other -> nil
        end
    end
  end

  # Whether a declaration can guard: its demand relation is one of the
  # scope, with a column for each key column, and each key column is
  # the relation's own.
  defp sound?(%IR.Relation{name: name, fields: fields, demand: {demand, columns}}, scope) do
    names = Enum.map(fields, & &1.name)

    key(demand) != key(name) and Enum.all?(columns, &(&1 in names)) and
      match?(
        %IR.Relation{fields: held} when length(held) == length(columns),
        scope.relations[key(demand)]
      )
  end

  # What each scope declares, by key: the top level's relations and
  # instances under `:top`, and each component's under its name, as an
  # instance of it holds them (its parent's, then its own). A name
  # declared twice is its first declaration, as the checker reads it.
  defp scopes(statements) do
    components =
      for %IR.Component{name: name} = component <- statements, into: %{}, do: {name, component}

    for {name, _component} <- components, into: %{top: scope(statements)} do
      {name, scope(body(name, components, []))}
    end
  end

  defp scope(statements) do
    Enum.reduce(statements, %{relations: %{}, instances: %{}}, fn
      %IR.Relation{name: name} = relation, scope ->
        %{scope | relations: Map.put_new(scope.relations, key(name), relation)}

      %IR.Init{name: name, component: component}, scope ->
        %{scope | instances: Map.put_new(scope.instances, key(name), component)}

      _other, scope ->
        scope
    end)
  end

  # Components that do not hold together (an unknown one, one that
  # inherits itself) are `Herbrand.Program`'s to refuse.
  defp body(name, components, seen) do
    case components do
      %{^name => %IR.Component{parent: parent, body: body}} when parent == nil ->
        body

      %{^name => %IR.Component{parent: parent, body: body}} ->
        if name in seen, do: body, else: body(parent, components, [name | seen]) ++ body

      _unknown ->
        []
    end
  end

  defp key(name), do: String.downcase(name)
end
