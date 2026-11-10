defmodule Herbrand.FlowLog.Emit do
  @moduledoc """
  Writes `Herbrand.IR` as FlowLog program text.

  `emit/2` writes one self-contained program: the IR already holds the
  statements of every included file, so nothing is included. Components
  are written as components and instantiated by FlowLog, not here.

  Only a whole program can be written. FlowLog's atoms are positional and
  its includes are files, so a unit that still holds a
  `Herbrand.IR.Include` or an atom with named arguments raises
  `ArgumentError`: link it first (`Herbrand.Link`).

  `files/2` writes linked programs as the tree of files their rule
  modules are: one file for each module, each `include` an `.include` of
  the included module's file.

  The layout is fixed: a statement starts at column 0, a component's
  statements are indented under it, and each literal of a rule's body
  has a line of its own. Reading the text back (`Herbrand.Dl.Parser`)
  gives the IR it was written from.
  """

  alias Herbrand.IR
  alias Herbrand.Link.Linked
  alias Herbrand.Link.Origins

  @typedoc """
  Options of `emit/2`:

    * `:docs` — doc comments by statement id (the `docs` of a
      `Herbrand.Dl.Parsed`), each written as `//` lines above its statement.
  """
  @type option :: {:docs, %{IR.id() => String.t()}}

  @typedoc """
  Options of `files/2`:

    * `:path` — required: a function from a rule module to the path of
      its file, relative to the tree's root (`"clientlib/calls.dl"`).
      Two modules never share a path.
    * `:header` — a function from a rule module to a comment that opens
      its file (where the file came from, say), or to `nil` for none.
  """
  @type files_option ::
          {:path, (module() -> Path.t())} | {:header, (module() -> String.t() | nil)}

  # Binding strength, weakest first, as FlowLog groups a flat expression.
  @operators %{
    add: {"+", 4},
    sub: {"-", 4},
    mul: {"*", 5},
    div: {"/", 5},
    mod: {"%", 5},
    pow: {"^", 6},
    bor: {"bor", 0},
    bxor: {"bxor", 1},
    band: {"band", 2},
    bshl: {"bshl", 3},
    bshr: {"bshr", 3},
    bshru: {"bshru", 3}
  }

  @compare_ops %{eq: "=", ne: "!=", lt: "<", le: "<=", gt: ">", ge: ">="}

  @doc "The program as FlowLog text."
  @spec emit(IR.Program.t(), [option()]) :: String.t()
  def emit(%IR.Program{statements: statements}, opts \\ []) do
    docs = Keyword.get(opts, :docs, %{})
    IO.iodata_to_binary(statements(Enum.with_index(statements), [], "", docs))
  end

  @doc """
  Linked programs as the files of their rule modules: `{path, text}` for
  every module any of the programs was linked from, sorted by path.

  A module's file holds the module's statements in order, each as the
  programs link it (arguments by position), and an `.include` of the
  included module's file, relative to its own, where the module includes
  one. So a program's entry file, read by FlowLog with its includes, is
  the program `emit/2` writes from the linked program, give or take the
  components nothing in that program instantiates: a module's file is
  the same file for every program, and holds a component as soon as one
  of the programs makes an instance of it. A component none of them
  instantiates is left out, as the linker leaves it out.

  Raises `ArgumentError` when two of the programs link one statement
  differently (a relation it reads has other fields in one of them):
  such a module has no one text.
  """
  @spec files([Linked.t()], [files_option()]) :: [{Path.t(), String.t()}]
  def files(linked, opts) when is_list(linked) do
    path = Keyword.fetch!(opts, :path)
    header = Keyword.get(opts, :header, fn _module -> nil end)
    lowered = Enum.reduce(linked, %{}, &lowered/2)

    modules =
      for %Linked{modules: modules} <- linked, {module, _} <- modules, uniq: true, do: module

    paths = Map.new(modules, &{&1, path.(&1)})

    case Enum.find(Enum.frequencies(Map.values(paths)), fn {_path, count} -> count > 1 end) do
      nil -> :ok
      {shared, _count} -> raise ArgumentError, "more than one rule module is written to #{shared}"
    end

    modules
    |> Enum.map(fn module ->
      {Map.fetch!(paths, module), file(module, Map.get(lowered, module, %{}), paths, header)}
    end)
    |> Enum.sort()
  end

  # Each statement of a linked program under the module and index it was
  # written at. Every program that holds a statement must hold the same.
  defp lowered(%Linked{program: program, origins: %Origins{statements: origins}}, acc) do
    program.statements
    |> Enum.with_index()
    |> Enum.reduce(acc, fn {statement, index}, acc ->
      {module, [local]} = elem(origins, index)

      case acc do
        %{^module => %{^local => ^statement}} ->
          acc

        %{^module => %{^local => _other}} ->
          raise ArgumentError,
                "statement #{local} of #{inspect(module)} links differently in two programs, " <>
                  "so the module has no one text"

        _new ->
          Map.update(acc, module, %{local => statement}, &Map.put(&1, local, statement))
      end
    end)
  end

  defp lowered(%Linked{origins: nil}, _acc) do
    raise ArgumentError,
          "a program with no record of its modules cannot be written as their files"
  end

  defp file(module, lowered, paths, header) do
    own = Map.fetch!(paths, module)

    entries =
      module.__herbrand__(:ir).statements
      |> Enum.with_index()
      |> Enum.flat_map(fn
        {%IR.Include{unit: included}, index} ->
          [{{:include_file, relative(Map.fetch!(paths, included), own)}, index}]

        {statement, index} ->
          case lowered do
            %{^index => linked} -> [{linked, index}]
            # Only a component nothing instantiates is in no program.
            _left_out when is_struct(statement, IR.Component) -> []
          end
      end)

    opening =
      case header.(module) do
        nil -> []
        text -> [doc(text, ""), "\n"]
      end

    IO.iodata_to_binary([opening, statements(entries, [], "", %{})])
  end

  # `path` as an include in the file at `from` spells it: relative to
  # that file's directory.
  defp relative(path, from) do
    {path, from} = strip_common(Path.split(path), Path.split(Path.dirname(from)) -- ["."])
    Path.join(Enum.map(from, fn _up -> ".." end) ++ path)
  end

  defp strip_common([same | path], [same | from]), do: strip_common(path, from)
  defp strip_common(path, from), do: {path, from}

  # `entries` are statements with their indexes among their siblings: a
  # statement's id does not move when a sibling is left out.
  defp statements(entries, prefix, indent, docs) do
    entries
    |> Enum.with_index()
    |> Enum.map(fn {{statement, index}, position} ->
      id = prefix ++ [index]
      doc = Map.get(docs, id)

      [
        if(position > 0 and spaced?(statement, doc), do: "\n", else: []),
        doc(doc, indent),
        statement(statement, id, indent, docs)
      ]
    end)
  end

  # A blank line sets off what reads as the start of something.
  defp spaced?(_statement, doc) when is_binary(doc), do: true
  defp spaced?(%IR.Rule{}, nil), do: true
  defp spaced?(%IR.Component{}, nil), do: true
  defp spaced?(%IR.Relation{}, nil), do: false
  defp spaced?(%IR.TypeDecl{}, nil), do: false
  defp spaced?(%IR.Fact{}, nil), do: false
  defp spaced?(%IR.Input{}, nil), do: false
  defp spaced?(%IR.Output{}, nil), do: false
  defp spaced?(%IR.Limit{}, nil), do: false
  defp spaced?(%IR.Init{}, nil), do: false
  defp spaced?({:include_file, _path}, nil), do: false

  defp doc(nil, _indent), do: []

  defp doc(doc, indent) do
    for line <- String.split(doc, "\n") do
      [indent, if(line == "", do: "//", else: ["// ", line]), "\n"]
    end
  end

  defp statement(%IR.Relation{name: name, fields: fields, mode: mode}, _id, indent, _docs) do
    fields = Enum.map_intersperse(fields, ", ", &[&1.name, ": ", column_type(&1.type)])
    [indent, ".decl ", name, "(", fields, ")", mode(mode), "\n"]
  end

  defp statement(%IR.TypeDecl{name: name, kind: kind, type: type}, _id, indent, _docs) do
    op = if kind == :alias, do: " = ", else: " <: "
    [indent, ".type ", name, op, type(type), "\n"]
  end

  defp statement(%IR.Input{relation: relation, params: params}, _id, indent, _docs),
    do: [indent, ".input ", relation, params(params), "\n"]

  defp statement(%IR.Output{relation: relation, params: params}, _id, indent, _docs),
    do: [indent, ".output ", relation, params(params), "\n"]

  defp statement(%IR.Limit{relation: relation, rows: rows}, _id, indent, _docs),
    do: [indent, ".limitsize ", relation, "(n=", Integer.to_string(rows), ")\n"]

  defp statement(%IR.Init{name: name, component: component}, _id, indent, _docs),
    do: [indent, ".init ", name, " = ", component, "\n"]

  defp statement(%IR.Component{name: name, parent: parent, body: body}, id, indent, docs) do
    parent = if parent, do: [" : ", parent], else: []
    members = statements(Enum.with_index(body), id, indent <> "  ", docs)
    [indent, ".comp ", name, parent, " {\n", members, indent, "}\n"]
  end

  defp statement(%IR.Fact{relation: relation, args: args}, _id, indent, _docs),
    do: [indent, relation, "(", exprs(args), ").\n"]

  defp statement(%IR.Rule{heads: heads, body: body}, _id, indent, _docs) do
    heads = Enum.map_intersperse(heads, ", ", &atom/1)
    body = Enum.map_intersperse(body, ",\n", &[indent, "  ", literal(&1)])
    [indent, heads, " :-\n", body, ".\n"]
  end

  # A module's include as `files/2` writes it: of the included module's file.
  defp statement({:include_file, path}, _id, indent, _docs),
    do: [indent, ".include ", string(path), "\n"]

  defp statement(%IR.Include{unit: unit}, _id, _indent, _docs) do
    raise ArgumentError,
          "the program still includes #{inspect(unit)}; only a linked program can be written"
  end

  defp mode(nil), do: []
  defp mode(:mutable), do: " mutable"
  defp mode(:static), do: " static"
  defp mode(:append), do: " append"

  defp params([]), do: []

  defp params(params) do
    params =
      Enum.map_intersperse(params, ", ", fn {name, value} -> [name, "=", string(value)] end)

    ["(", params, ")"]
  end

  defp column_type({:min, type}), do: ["min<", type(type), ">"]
  defp column_type({:max, type}), do: ["max<", type(type), ">"]
  defp column_type(type), do: type(type)

  # argus's rules say `number` and `symbol`, FlowLog's aliases of `int32`
  # and `string`.
  defp type(:symbol), do: "symbol"
  defp type(:int32), do: "number"
  defp type({:named, name}), do: name

  defp type({:tuple, fields}) do
    fields = Enum.map_intersperse(fields, ", ", fn {name, type} -> [name, ": ", type(type)] end)
    ["(", fields, ")"]
  end

  defp type(primitive) when is_atom(primitive), do: Atom.to_string(primitive)

  defp atom(%IR.Atom{relation: relation, args: args}), do: [relation, "(", exprs(args), ")"]

  defp literal(%IR.Atom{} = atom), do: atom(atom)
  defp literal(%IR.Not{literal: literal}), do: ["!", literal(literal)]

  defp literal(%IR.StringConstraint{op: op, left: left, right: right}),
    do: [Atom.to_string(op), "(", expr(left), ", ", expr(right), ")"]

  defp literal(%IR.Compare{op: op, left: left, right: right}),
    do: [expr(left), " ", Map.fetch!(@compare_ops, op), " ", expr(right)]

  defp literal(%IR.Or{alternatives: alternatives}),
    do: ["(", Enum.map_intersperse(alternatives, " ; ", &conjunction/1), ")"]

  defp conjunction(literals), do: Enum.map_intersperse(literals, ", ", &literal/1)

  defp exprs({:named, named}) do
    fields = Enum.map_join(named, ", ", &elem(&1, 0))

    raise ArgumentError,
          "an atom names its arguments (#{fields}); only a linked program can be written"
  end

  defp exprs(exprs), do: Enum.map_intersperse(exprs, ", ", &expr/1)

  defp expr(%IR.Var{name: name}), do: name
  defp expr(%IR.Wildcard{}), do: "_"
  defp expr(%IR.Int{value: value}), do: Integer.to_string(value)
  defp expr(%IR.Str{value: value}), do: string(value)
  defp expr(%IR.Float{text: text}), do: text
  defp expr(%IR.Bool{value: true}), do: "True"
  defp expr(%IR.Bool{value: false}), do: "False"
  defp expr(%IR.Call{name: name, args: args}), do: [name, "(", exprs(args), ")"]
  defp expr(%IR.Tuple{elements: [element]}), do: ["(", expr(element), ",)"]
  defp expr(%IR.Tuple{elements: elements}), do: ["(", exprs(elements), ")"]
  defp expr(%IR.Cast{expr: expr, type: type}), do: ["as(", factor(expr), ", ", type(type), ")"]

  defp expr(%IR.Aggregate{op: :count, target: nil, body: body}),
    do: ["count : ", aggregate_body(body)]

  defp expr(%IR.Aggregate{op: op, target: target, body: body}),
    do: [Atom.to_string(op), " ", expr(target), " : ", aggregate_body(body)]

  defp expr(%IR.BinOp{op: op, left: left, right: right}) do
    {spelling, strength} = Map.fetch!(@operators, op)

    # Operators of one strength group from the left, except `^`.
    {left_floor, right_floor} =
      if op == :pow, do: {strength + 1, strength}, else: {strength, strength + 1}

    [operand(left, left_floor), " ", spelling, " ", operand(right, right_floor)]
  end

  # An operand that binds more weakly than its place allows is grouped.
  defp operand(%IR.BinOp{op: op} = expr, floor) do
    {_spelling, strength} = Map.fetch!(@operators, op)
    if strength < floor, do: ["(", expr(expr), ")"], else: expr(expr)
  end

  # An aggregate reads to the end of its body, so it is grouped too.
  defp operand(%IR.Aggregate{} = expr, _floor), do: ["(", expr(expr), ")"]
  defp operand(expr, _floor), do: expr(expr)

  # A cast's operand is one factor.
  defp factor(%IR.BinOp{} = expr), do: ["(", expr(expr), ")"]
  defp factor(expr), do: expr(expr)

  # A lone atom needs no braces.
  defp aggregate_body([%IR.Atom{} = atom]), do: atom(atom)
  defp aggregate_body(literals), do: ["{ ", conjunction(literals), " }"]

  # A quoted string in Rust's syntax, which is FlowLog's.
  defp string(value), do: [?", escape(value, []), ?"]

  defp escape(<<>>, acc), do: Enum.reverse(acc)
  defp escape(<<?\\, rest::binary>>, acc), do: escape(rest, ["\\\\" | acc])
  defp escape(<<?", rest::binary>>, acc), do: escape(rest, ["\\\"" | acc])
  defp escape(<<?\n, rest::binary>>, acc), do: escape(rest, ["\\n" | acc])
  defp escape(<<?\r, rest::binary>>, acc), do: escape(rest, ["\\r" | acc])
  defp escape(<<?\t, rest::binary>>, acc), do: escape(rest, ["\\t" | acc])
  defp escape(<<0, rest::binary>>, acc), do: escape(rest, ["\\0" | acc])

  defp escape(<<c, rest::binary>>, acc) when c < 0x20 or c == 0x7F,
    do: escape(rest, [["\\x", Base.encode16(<<c>>)] | acc])

  defp escape(<<c::utf8, rest::binary>>, acc), do: escape(rest, [<<c::utf8>> | acc])
end
