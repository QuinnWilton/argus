defmodule Herbrand.Pass.Names do
  @moduledoc false

  # Leaves every name of an instance with no dot in it.
  #
  # An instance's relation is named `walk.reaches`, which is the name a
  # program declares it by and the name a solve's results use. A dot is
  # not a name FlowLog's text can declare, so a program written out for
  # it names the relation `walk__reaches` (`Herbrand.Pass.flat_name/1`),
  # and a type an instance declares likewise. An input or an output so
  # renamed keeps its file: a directive that names no file is given the
  # one the dotted name had (`walk.reaches.csv`).
  #
  # The checker refuses a program that declares a relation under a name
  # this pass makes for another (`Herbrand.Check.Features`). Two
  # relations, or two types, that come to one name all the same are
  # refused here.

  @behaviour Herbrand.Pass

  alias Herbrand.IR

  @separator "__"

  @impl true
  def feature, do: :instance_names

  @impl true
  def used?(%IR.Program{statements: statements}) do
    Enum.any?(statements, fn
      %IR.Relation{name: name} -> dotted?(name)
      %IR.TypeDecl{name: name} -> dotted?(name)
      _other -> false
    end)
  end

  defp dotted?(name), do: String.contains?(name, ".")

  @doc "The name an instance's relation or type has once the pass has run."
  @spec flat(String.t()) :: String.t()
  def flat(name) when is_binary(name), do: String.replace(name, ".", @separator)

  @doc """
  The name each relation the pass renames was declared by, by the name
  the pass gives it.
  """
  @spec written(IR.Program.t()) :: %{String.t() => String.t()}
  def written(%IR.Program{statements: statements}) do
    for %IR.Relation{name: name} <- statements, dotted?(name), into: %{}, do: {flat(name), name}
  end

  @impl true
  def lower(%IR.Program{statements: statements}) do
    renamed = Enum.map(statements, &statement/1)
    distinct!(renamed)
    {%IR.Program{statements: renamed}, Enum.to_list(0..(length(statements) - 1)//1)}
  end

  defp statement(%IR.TypeDecl{name: name, type: type, made_by: makers} = decl),
    do: %{decl | name: flat(name), type: type(type), made_by: makers && Enum.map(makers, &flat/1)}

  defp statement(%IR.Relation{name: name, fields: fields, demand: demand} = relation) do
    %{
      relation
      | name: flat(name),
        fields: Enum.map(fields, &%{&1 | type: column(&1.type)}),
        demand: demand && {flat(elem(demand, 0)), elem(demand, 1)}
    }
  end

  # A renamed input or output still reads or writes the file its dotted
  # name names.
  defp statement(%IR.Input{relation: relation} = input),
    do: %{input | relation: flat(relation), params: filed(input, ".facts")}

  defp statement(%IR.Output{relation: relation} = output),
    do: %{output | relation: flat(relation), params: filed(output, ".csv")}

  defp statement(%IR.Limit{relation: relation} = limit), do: %{limit | relation: flat(relation)}

  defp statement(%IR.Fact{relation: relation} = fact), do: %{fact | relation: flat(relation)}

  defp statement(%IR.Rule{heads: heads, body: body} = rule),
    do: %{rule | heads: Enum.map(heads, &atom/1), body: Enum.map(body, &literal/1)}

  defp filed(%{relation: relation, params: params}, extension) do
    if flat(relation) == relation or List.keymember?(params, "filename", 0),
      do: params,
      else: params ++ [{"filename", relation <> extension}]
  end

  defp column({lattice, type}) when lattice in [:min, :max, :witness], do: {lattice, type(type)}
  defp column(type), do: type(type)

  defp type({:named, name}), do: {:named, flat(name)}
  defp type({:tuple, fields}), do: {:tuple, for({name, type} <- fields, do: {name, type(type)})}

  defp type({:union, constructors}) do
    {:union,
     for {name, fields} <- constructors do
       {name, for({field, type} <- fields, do: {field, type(type)})}
     end}
  end

  defp type({:list, element, max}), do: {:list, type(element), max}
  defp type(primitive) when is_atom(primitive), do: primitive

  defp atom(%IR.Atom{relation: relation, args: args} = atom),
    do: %{atom | relation: flat(relation), args: args(args)}

  defp args({:named, named}), do: {:named, for({field, value} <- named, do: {field, expr(value)})}
  defp args(args), do: Enum.map(args, &expr/1)

  defp literal(%IR.Atom{} = atom), do: atom(atom)
  defp literal(%IR.Not{literal: literal} = negation), do: %{negation | literal: literal(literal)}

  defp literal(%IR.Or{alternatives: alternatives} = disjunction) do
    alternatives = Enum.map(alternatives, fn all -> Enum.map(all, &literal/1) end)
    %{disjunction | alternatives: alternatives}
  end

  defp literal(%{left: left, right: right} = compare),
    do: %{compare | left: expr(left), right: expr(right)}

  # A value names a relation only inside an aggregate, and a type only
  # in a cast.
  defp expr(%IR.Aggregate{target: target, body: body} = aggregate),
    do: %{aggregate | target: target && expr(target), body: Enum.map(body, &literal/1)}

  defp expr(%IR.Cast{expr: inner, type: type} = cast),
    do: %{cast | expr: expr(inner), type: type(type)}

  defp expr(value), do: IR.map_parts(value, &expr/1)

  # Names are matched without regard to case, as FlowLog matches them.
  defp distinct!(statements) do
    relations = for %IR.Relation{name: name} <- statements, do: name
    types = for %IR.TypeDecl{name: name} <- statements, do: name

    for {names, what} <- [{relations, "relation"}, {types, "type"}],
        {_key, [name, _other | _]} <- Enum.group_by(names, &Herbrand.Name.key/1) do
      raise Herbrand.Pass.Error,
            "#{what} `#{name}` is declared twice once its instance's name is written with " <>
              "no dot; name one of them otherwise"
    end

    :ok
  end
end
