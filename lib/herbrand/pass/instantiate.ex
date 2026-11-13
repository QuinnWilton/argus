defmodule Herbrand.Pass.Instantiate do
  @moduledoc false

  # The first lowering pass: a program with its components instantiated.
  #
  # `run/2` takes a whole program and gives the same program with no
  # `Herbrand.IR.Component` and no `Herbrand.IR.Init`: every relation and
  # type an instance declares is declared at the top level under its
  # instance's name (`walk.reaches`, `runs.walk.reaches` for an instance
  # made inside one), and every rule, fact and directive of an instance is
  # a top-level statement whose references say those names. Names resolve
  # as `Herbrand.Program` resolves them, which is as FlowLog does.
  #
  # A program that holds no component and no instance is returned as it
  # is.
  #
  # ## Names
  #
  # An instance's relation is named with a dot by default, which is the
  # name FlowLog reports it under and the name a solve's results use. A
  # dot is not a name FlowLog's text can declare, so a program to be
  # written out names them another way: `separator: "__"` declares
  # `walk__reaches`. An input or output so renamed keeps its file: a
  # directive that names no file is given the one the dotted name had
  # (`walk.reaches.csv`).
  #
  # Two relations, or two types, that come to one name are an error
  # (`:duplicate_relation`, `:duplicate_type`): a separator must be chosen
  # that no name of the program already holds.
  #
  # ## Order
  #
  # The flat program declares its types and then its relations, the top
  # level's first and then each instance's, which is the order FlowLog
  # lists them in: the flat program's manifest (`Herbrand.Program`) is
  # the original's. Rules, facts and directives follow in the order of
  # the top level, an instance's standing where its `Herbrand.IR.Init`
  # stood: its rules, then its facts, then its directives.

  @behaviour Herbrand.Pass

  alias Herbrand.IR
  alias Herbrand.Program

  @impl true
  def feature, do: :components

  @impl true
  def used?(%IR.Program{statements: statements}),
    do: Enum.any?(statements, &(is_struct(&1, IR.Component) or is_struct(&1, IR.Init)))

  @doc """
  The program with its components instantiated under dotted names
  (`run!/2`), as a pass of `Herbrand.Pass`, with where each statement
  came from (`traced!/2`).
  """
  @impl true
  def lower(%IR.Program{} = program), do: traced!(program)

  @typedoc """
  Options of `run/2`:

    * `:separator` — what joins an instance's name to its member's
      (default `"."`).
  """
  @type option :: {:separator, String.t()}

  @doc "The program with its components instantiated, or why its names do not resolve."
  @spec run(IR.Program.t(), [option()]) :: {:ok, IR.Program.t()} | {:error, Program.Error.t()}
  def run(%IR.Program{} = program, opts \\ []) do
    {:ok, run!(program, opts)}
  rescue
    error in Program.Error -> {:error, error}
  end

  @doc "The program with its components instantiated (`run/2`), raising `Herbrand.Program.Error`."
  @spec run!(IR.Program.t(), [option()]) :: IR.Program.t()
  def run!(%IR.Program{} = program, opts \\ []) do
    {flat, _sources} = traced!(program, opts)
    flat
  end

  @doc """
  The program with its components instantiated (`run!/2`), and for each
  of its statements the index of the top-level statement it was made
  from: a top-level statement's own, and for what an instance declares
  or derives the `Herbrand.IR.Init` that made the instance (the
  outermost one, for an instance made inside a component). A component
  is the source of nothing: what it holds stands where it is
  instantiated.
  """
  @spec traced!(IR.Program.t(), [option()]) :: {IR.Program.t(), Herbrand.Pass.sources()}
  def traced!(%IR.Program{statements: written} = program, opts \\ []) do
    separator = Keyword.get(opts, :separator, ".")

    if used?(program) do
      flat = Program.instantiate(program)
      rename = &String.replace(&1, ".", separator)

      statements =
        for {statement, origin} <-
              flat.rules ++ flat.facts ++ flat.inputs ++ flat.outputs ++ flat.limits do
          {statement(statement, rename), place(origin)}
        end

      # Stable: what one instance makes of a kind stays in the order
      # it was made in.
      placed =
        Enum.map(flat.types, fn {decl, origin} -> {type_decl(decl, rename), place(origin)} end) ++
          Enum.map(flat.relations, &{relation(&1, rename), place(&1)}) ++
          Enum.sort_by(statements, fn {_statement, place} -> place end)

      {flat_statements, sources} = Enum.unzip(placed)
      distinct!(flat_statements)
      {%IR.Program{statements: flat_statements}, sources}
    else
      {program, Enum.to_list(0..(length(written) - 1)//1)}
    end
  end

  # Where a statement stands at the top level: its own index, or that of
  # the outermost instantiation it was made through.
  defp place(%{via: [[index | _] | _]}), do: index
  defp place(%{id: [index | _], via: []}), do: index

  defp type_decl(%IR.TypeDecl{name: name, type: type} = decl, rename),
    do: %{decl | name: rename.(name), type: type(type, rename)}

  defp relation(%{name: name, fields: fields} = relation, rename) do
    %IR.Relation{
      name: rename.(name),
      fields: Enum.map(fields, &%{&1 | type: column(&1.type, rename)}),
      mode: relation.mode,
      library: relation.library,
      shared: relation.shared,
      prefer: relation.prefer,
      inline: relation.inline
    }
  end

  defp column({lattice, type}, rename) when lattice in [:min, :max, :witness],
    do: {lattice, type(type, rename)}

  defp column(type, rename), do: type(type, rename)

  defp type({:named, name}, rename), do: {:named, rename.(name)}

  defp type({:tuple, fields}, rename),
    do: {:tuple, for({name, type} <- fields, do: {name, type(type, rename)})}

  defp type({:union, constructors}, rename) do
    {:union,
     for {name, fields} <- constructors do
       {name, for({field, type} <- fields, do: {field, type(type, rename)})}
     end}
  end

  defp type({:list, element, max}, rename), do: {:list, type(element, rename), max}
  defp type(primitive, _rename) when is_atom(primitive), do: primitive

  # A renamed input or output still reads or writes the file its dotted
  # name names.
  defp statement(%IR.Input{relation: relation} = input, rename),
    do: %{input | relation: rename.(relation), params: filed(input, ".facts", rename)}

  defp statement(%IR.Output{relation: relation} = output, rename),
    do: %{output | relation: rename.(relation), params: filed(output, ".csv", rename)}

  defp statement(%IR.Limit{relation: relation} = limit, rename),
    do: %{limit | relation: rename.(relation)}

  defp statement(%IR.Fact{relation: relation} = fact, rename),
    do: %{fact | relation: rename.(relation)}

  defp statement(%IR.Rule{heads: heads, body: body} = rule, rename) do
    %{
      rule
      | heads: Enum.map(heads, &atom(&1, rename)),
        body: Enum.map(body, &literal(&1, rename))
    }
  end

  defp filed(%{relation: relation, params: params}, extension, rename) do
    if rename.(relation) == relation or List.keymember?(params, "filename", 0),
      do: params,
      else: params ++ [{"filename", relation <> extension}]
  end

  defp atom(%IR.Atom{relation: relation, args: args} = atom, rename),
    do: %{atom | relation: rename.(relation), args: args(args, rename)}

  defp args({:named, named}, rename),
    do: {:named, for({field, value} <- named, do: {field, expr(value, rename)})}

  defp args(args, rename), do: Enum.map(args, &expr(&1, rename))

  defp literal(%IR.Atom{} = atom, rename), do: atom(atom, rename)

  defp literal(%IR.Not{literal: literal} = negation, rename),
    do: %{negation | literal: literal(literal, rename)}

  defp literal(%IR.Or{alternatives: alternatives} = disjunction, rename) do
    alternatives = Enum.map(alternatives, fn all -> Enum.map(all, &literal(&1, rename)) end)
    %{disjunction | alternatives: alternatives}
  end

  defp literal(%IR.StringConstraint{left: left, right: right} = constraint, rename),
    do: %{constraint | left: expr(left, rename), right: expr(right, rename)}

  defp literal(%IR.Compare{left: left, right: right} = compare, rename),
    do: %{compare | left: expr(left, rename), right: expr(right, rename)}

  # A value names a relation only inside an aggregate, and a type only in
  # a cast.
  defp expr(%IR.Aggregate{target: target, body: body} = aggregate, rename) do
    %{
      aggregate
      | target: target && expr(target, rename),
        body: Enum.map(body, &literal(&1, rename))
    }
  end

  defp expr(%IR.BinOp{left: left, right: right} = op, rename),
    do: %{op | left: expr(left, rename), right: expr(right, rename)}

  defp expr(%IR.Call{args: args} = call, rename),
    do: %{call | args: Enum.map(args, &expr(&1, rename))}

  defp expr(%IR.Tuple{elements: elements} = tuple, rename),
    do: %{tuple | elements: Enum.map(elements, &expr(&1, rename))}

  defp expr(%IR.Cast{expr: inner, type: type} = cast, rename),
    do: %{cast | expr: expr(inner, rename), type: type(type, rename)}

  defp expr(%struct{} = term, rename) when struct in [IR.Construct, IR.Cons],
    do: IR.map_parts(term, &expr(&1, rename))

  defp expr(%IR.Nil{} = empty, _rename), do: empty
  defp expr(%IR.Var{} = var, _rename), do: var
  defp expr(%IR.Wildcard{} = wildcard, _rename), do: wildcard
  defp expr(%IR.Int{} = int, _rename), do: int
  defp expr(%IR.Str{} = str, _rename), do: str
  defp expr(%IR.Float{} = float, _rename), do: float
  defp expr(%IR.Bool{} = bool, _rename), do: bool

  # Names are matched without regard to case, as FlowLog matches them.
  defp distinct!(statements) do
    relations = for %IR.Relation{name: name} <- statements, do: name
    types = for %IR.TypeDecl{name: name} <- statements, do: name

    for {names, kind, what} <- [
          {relations, :duplicate_relation, "relation"},
          {types, :duplicate_type, "type"}
        ],
        {_key, [name, _other | _]} <- Enum.group_by(names, &String.downcase/1) do
      raise Program.Error,
        kind: kind,
        name: name,
        message: "#{what} `#{name}` is declared twice once the program's instances are made"
    end

    :ok
  end
end
