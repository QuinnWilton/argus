defmodule Herbrand.Pass.Demand do
  @moduledoc false

  # Writes each demanded relation's guard into the rules that derive it.
  #
  # `relation site_request(func: func_id, site: instr_id), demand:
  # [:func]` says the relation is derived only for the keys the relation
  # of its keys, `site_request_asked`, holds. It means every rule of the
  # relation read with that relation's atom in its body, over the head's
  # values in the named columns (`docs/herbrand/semantics.md`, "Demand"):
  #
  #     rule site_request(f, s), do: call_site(f, s)
  #
  # is the rule
  #
  #     rule site_request(f, s) do
  #       site_request_asked(f)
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
  # The pass reads a program with no component in it
  # (`Herbrand.Elaborated`), where every relation has one name and a
  # relation says its demand relation by that name: `walk.reaches` is
  # asked for by `walk.reaches_asked`. A rule of several heads whose
  # atoms differ is not read with a guard: the checker refuses it
  # (`:demand_heads`), and `lower/1`, which is given a program the
  # checker accepts, writes a rule of several heads once for each.
  #
  # A declaration that does not hold together (no such demand relation,
  # a key column the relation does not have, the wrong number of them)
  # guards nothing here, and is the checker's to report.

  @behaviour Herbrand.Pass

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.Check.Normal
  alias Herbrand.IR
  alias Herbrand.Program

  @impl true
  def feature, do: :demand

  @impl true
  def used?(%IR.Program{statements: statements}),
    do: Enum.any?(statements, &match?(%IR.Relation{demand: demand} when demand != nil, &1))

  @impl true
  def lower(%IR.Program{statements: statements} = program) do
    if used?(program) do
      relations =
        scope(
          for %IR.Relation{name: name, fields: fields, demand: demand} <- statements,
              do: {name, fields, demand}
        )

      {lowered, sources} =
        statements
        |> Enum.with_index()
        |> Enum.flat_map(fn {statement, index} ->
          Enum.map(written(statement, relations), &{&1, index})
        end)
        |> Enum.unzip()

      {%IR.Program{statements: lowered}, sources}
    else
      {program, Enum.to_list(0..(length(statements) - 1)//1)}
    end
  end

  @doc """
  A program instantiated (`Herbrand.Program.instantiate/1`) as whoever
  reads its names reads it: each rule and fact of a demanded relation
  with the demand relation's atom after its body, a fact as the rule
  that makes it, every statement in its place. The declarations keep
  their `demand`.

  `unguarded` holds the rules that derive a demanded relation and are
  not read so: a rule of several heads whose guards differ, and the
  rule a binding of an instance stands for.
  """
  @spec read(Program.instantiated()) :: Program.read()
  def read(%{relations: declared, statements: statements} = flat) do
    relations =
      scope(
        for %{name: name, fields: fields, demand: demand} <- declared,
            do: {name, fields, demand && {demand.relation, demand.columns}}
      )

    if Enum.any?(relations, fn {_key, %{demand: demand}} -> demand != nil end) do
      {statements, unguarded} =
        Enum.map_reduce(statements, [], fn {statement, origin} = entry, unguarded ->
          case binding?(origin) || guarded(statement, relations) do
            {:ok, %IR.Rule{body: body} = rule, literals} ->
              {{%{rule | body: body ++ literals}, origin}, unguarded}

            :none ->
              {entry, unguarded}

            _binding_or_several ->
              if demanded?(statement, relations),
                do: {entry, [entry | unguarded]},
                else: {entry, unguarded}
          end
        end)

      flat
      |> Map.merge(Program.Flat.stated(statements))
      |> Map.put(:unguarded, Enum.reverse(unguarded))
    else
      Map.put(flat, :unguarded, [])
    end
  end

  # The rule a binding of an instance stands for gives its member every
  # row of a relation, and takes no guard.
  defp binding?(%{id: id}), do: match?({:bind, _at}, List.last(id))

  defp demanded?(%IR.Rule{heads: heads}, relations) do
    Enum.any?(heads, fn %IR.Atom{relation: name} ->
      match?(%{demand: demand} when demand != nil, relations[key(name)])
    end)
  end

  # A statement as the statements it is lowered to.
  defp written(%IR.Relation{demand: demand} = relation, _relations) when demand != nil,
    do: [%{relation | demand: nil}]

  defp written(statement, relations) do
    case guarded(statement, relations) do
      {:ok, %IR.Rule{body: body} = rule, literals} ->
        [%{rule | body: literals ++ body}]

      :several ->
        %IR.Rule{heads: heads} = statement
        Enum.flat_map(heads, &written(%{statement | heads: [&1]}, relations))

      :none ->
        [statement]
    end
  end

  # The rule a statement is read as, less its guard, and the guard's
  # literals; `:several` for a rule whose heads take different guards,
  # and `:none` for a statement that takes none.
  defp guarded(%IR.Rule{heads: heads} = rule, relations) do
    case heads |> Enum.map(&guard(&1, rule, relations)) |> Enum.uniq() do
      [nil] -> :none
      [literals] -> {:ok, rule, literals}
      _different -> :several
    end
  end

  # A fact that is not constants is no fact, and is left for the checker
  # to say so.
  defp guarded(%IR.Fact{relation: relation, args: args}, relations) do
    rule = %IR.Rule{heads: [%IR.Atom{relation: relation, args: args}], body: []}

    with true <- args |> IR.values() |> Enum.all?(&Normal.ground?/1),
         [_ | _] = literals <- guard(hd(rule.heads), rule, relations) do
      {:ok, rule, literals}
    else
      _other -> :none
    end
  end

  defp guarded(_statement, _relations), do: :none

  # The literals that guard one head: the demand relation's atom, and an
  # equality for each of the head's key values that an atom cannot hold.
  defp guard(%IR.Atom{relation: spelled, args: args}, rule, relations) do
    with %{fields: fields, demand: {name, columns}} = relation <- relations[key(spelled)],
         true <- sound?(relation, relations),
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

  # Whether a declaration can guard: its demand relation is declared,
  # with a column for each key column, and each key column is the
  # relation's own.
  defp sound?(%{name: name, fields: fields, demand: {demand, columns}}, relations) do
    names = Enum.map(fields, & &1.name)

    key(demand) != key(name) and Enum.all?(columns, &(&1 in names)) and
      match?(%{fields: held} when length(held) == length(columns), relations[key(demand)])
  end

  # The program's relations by key, each with its columns and its
  # demand. A name declared twice is its first declaration, as the
  # checker reads it.
  defp scope(relations) do
    Enum.reduce(relations, %{}, fn {name, fields, demand}, scope ->
      Map.put_new(scope, key(name), %{name: name, fields: fields, demand: demand})
    end)
  end
end
