defmodule Herbrand.FlowLog.Emit do
  @moduledoc """
  Writes `Herbrand.IR` as FlowLog program text.

  `emit/2` writes one self-contained program: the IR already holds the
  statements of every included file, so nothing is included. Components
  are written as components and instantiated by FlowLog, not here.

  Only a whole program can be written. FlowLog's atoms are positional and
  its includes are files, so a unit that still holds a
  `Herbrand.IR.Include` or an atom with named arguments raises
  `ArgumentError`: link it first (`Herbrand.Link`). So does a program
  that holds a preference, a witness column, an inline relation, a
  `range`, a union or a list type, or a term of one, which FlowLog's
  text has no words for: lower it first (`Herbrand.Pass`).

  `files/2` writes linked programs as the tree of files their rule
  modules are: one file for each module, each `include` an `.include` of
  the included module's file.

  The layout is fixed: a statement starts at column 0, a component's
  statements are indented under it, and each literal of a rule's body
  has a line of its own. Reading the text back (`Herbrand.Dl.Parser`)
  gives the IR it was written from.

  ## Stability

  Documented, not promised: the text follows the language and the
  FlowLog revision a host pins. `Herbrand.FlowLog.prepare/2` is the
  stable way to it. While Herbrand is 0.x a minor release may change it;
  a caller pins `~> 0.1.0` (see `Herbrand`, "What is promised").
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
  the same file for every program that links it one way, and holds a
  component as soon as one of those programs makes an instance of it. A
  component none of them instantiates is left out, as the linker leaves
  it out.

  A lowered program is written where its statements came from
  (`Herbrand.Pass`, "Where a lowered statement came from"). Where a pass
  had to instantiate a program's components (for an inline relation or
  a `range`, and for a union or list type), the file of the module that
  makes an instance holds what the instance declares and derives, in
  the place of its `.init`, and an inline relation's module says nothing
  of it. Two programs one of which is lowered so link such a module two
  ways, and it is written once for each (below).

  ## A module that links two ways

  A shared relation (`Herbrand.Rules`) is a derived relation in the
  program that derives it and an input in every other, so the module
  that declares it has one text for each: in the readers' it is declared
  `mutable` with an `.input`, and in the deriver's it is declared
  plainly. FlowLog refuses `mutable` on a relation rules derive, and
  the engine's host refuses an input that is not `mutable`, so no one
  declaration serves both; and an `.include` names one file, so the
  two are two files. Such a module is written once for each way it
  links. The file at the module's own path is the one for the program
  whose entry the module is, or else the one most programs read (the
  first of them, among equals); each other is beside it, named for the
  first program that reads it:
  `shared/graph.for_reach.dl` is `Shared.Graph` as the program at
  `reach.dl` links it. A module that includes one is itself written once
  for each file it has to name, and a program's entry file is always at
  its own path.

  Raises `ArgumentError` when two modules would be written to one path.
  """
  @spec files([Linked.t()], [files_option()]) :: [{Path.t(), String.t()}]
  def files(linked, opts) when is_list(linked) do
    path = Keyword.fetch!(opts, :path)
    header = Keyword.get(opts, :header, fn _module -> nil end)
    programs = Enum.map(linked, &{&1.entry, &1.modules, lowered(&1)})

    modules =
      for %Linked{modules: modules} <- linked, {module, _} <- modules, uniq: true, do: module

    forms = Enum.reduce(leaves_first(modules), %{}, &forms(&1, programs, &2))
    paths = paths(forms, path)

    files =
      for {module, module_forms} <- forms, {form, index} <- Enum.with_index(module_forms) do
        own = Map.fetch!(paths, {module, index})
        included = fn child -> Map.fetch!(paths, {child, Map.fetch!(form.includes, child)}) end
        {own, file(module, form.statements, own, included, header)}
      end

    case Enum.find(Enum.frequencies_by(files, &elem(&1, 0)), fn {_path, count} -> count > 1 end) do
      nil -> Enum.sort(files)
      {shared, _count} -> raise ArgumentError, "more than one rule module is written to #{shared}"
    end
  end

  # Each module's statements as one program links them, by the index
  # each was written at: `%{module => %{index => [statement]}}`. A
  # relation the linker made an input holds its `input` too.
  defp lowered(%Linked{program: program, origins: %Origins{statements: origins}}) do
    program.statements
    |> Enum.with_index()
    |> Enum.reduce(%{}, fn {statement, index}, acc ->
      {module, [local]} = elem(origins, index)

      Map.update(acc, module, %{local => [statement]}, fn statements ->
        Map.update(statements, local, [statement], &(&1 ++ [statement]))
      end)
    end)
  end

  defp lowered(%Linked{origins: nil}) do
    raise ArgumentError,
          "a program with no record of its modules cannot be written as their files"
  end

  # The modules with every module after the ones it includes.
  defp leaves_first(modules) do
    {ordered, _seen} =
      Enum.reduce(modules, {[], %{}}, fn module, acc -> visit(module, acc) end)

    Enum.reverse(ordered)
  end

  defp visit(module, {_ordered, seen} = acc) when is_map_key(seen, module), do: acc

  defp visit(module, {ordered, seen}) do
    {ordered, seen} =
      Enum.reduce(
        module.__herbrand__(:includes),
        {ordered, Map.put(seen, module, true)},
        &visit/2
      )

    {[module | ordered], seen}
  end

  # The ways `module` links, in the order programs are first found to
  # need each: `%{statements, includes, programs}`, the statements of
  # every program that links it this way (they differ only in the
  # components each leaves out), which form of each included module its
  # file names, and those programs' entries. Every included module's
  # forms are in `forms` already.
  defp forms(module, programs, forms) do
    includes = module.__herbrand__(:includes)

    found =
      for {entry, modules, lowered} <- programs, is_map_key(modules, module) do
        {entry, Map.get(lowered, module, %{})}
      end

    module_forms =
      Enum.reduce(found, [], fn {entry, statements}, acc ->
        named = Map.new(includes, &{&1, form_of(forms, &1, entry)})

        case Enum.find_index(acc, &(&1.includes == named and agree?(&1.statements, statements))) do
          nil ->
            acc ++ [%{statements: statements, includes: named, programs: [entry]}]

          index ->
            List.update_at(acc, index, fn form ->
              %{
                form
                | statements: Map.merge(form.statements, statements),
                  programs: form.programs ++ [entry]
              }
            end)
        end
      end)

    Map.put(forms, module, module_forms)
  end

  # Which of an included module's forms a program links.
  defp form_of(forms, module, entry) do
    forms |> Map.fetch!(module) |> Enum.find_index(&(entry in &1.programs))
  end

  # Two programs link a module one way when every statement both hold is
  # the same statement, and what only one holds is a component the
  # other makes no instance of.
  defp agree?(one, other) do
    Enum.all?(Map.keys(one) ++ Map.keys(other), fn index ->
      case {one, other} do
        {%{^index => statements}, %{^index => others}} -> statements == others
        {%{^index => statements}, _left_out} -> match?([%IR.Component{}], statements)
        {_left_out, %{^index => others}} -> match?([%IR.Component{}], others)
      end
    end)
  end

  # Where each form of each module is written.
  defp paths(forms, path) do
    for {module, module_forms} <- forms,
        own = path.(module),
        plain = plain(module, module_forms),
        {form, index} <- Enum.with_index(module_forms),
        into: %{} do
      if index == plain do
        {{module, index}, own}
      else
        label = hd(form.programs) |> path.() |> Path.rootname() |> String.replace("/", "_")
        {{module, index}, Path.rootname(own) <> ".for_" <> label <> Path.extname(own)}
      end
    end
  end

  # The form at the module's own path: its own program's, else the one
  # most programs link, the first among equals.
  defp plain(module, forms) do
    case Enum.find_index(forms, &(module in &1.programs)) do
      nil ->
        {_form, index} =
          forms
          |> Enum.with_index()
          |> Enum.max_by(fn {form, index} -> {length(form.programs), -index} end)

        index

      index ->
        index
    end
  end

  defp file(module, lowered, own, included, header) do
    entries =
      module.__herbrand__(:ir).statements
      |> Enum.with_index()
      |> Enum.flat_map(fn {statement, index} ->
        case {statement, lowered} do
          {%IR.Include{unit: unit}, _lowered} ->
            [{{:include_file, relative(included.(unit), own)}, index}]

          {_statement, %{^index => linked}} ->
            Enum.map(linked, &{&1, index})

          # What no program holds is written by none: a component
          # nothing instantiates, or one a pass instantiated where its
          # instance is made, and an inline relation with its rules,
          # written into their readers.
          {_statement, _left_out} ->
            []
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

  defp statement(%IR.Relation{name: name, prefer: by}, _id, _indent, _docs) when by != nil,
    do: unlowered!("the relation `#{name}` has a preference")

  defp statement(%IR.Relation{name: name, inline: true}, _id, _indent, _docs),
    do: unlowered!("the relation `#{name}` is inline")

  defp statement(%IR.Relation{name: name, demand: demand}, _id, _indent, _docs)
       when demand != nil,
       do: unlowered!("the relation `#{name}` is demanded")

  defp statement(%IR.Relation{name: name, fields: fields, mode: mode}, _id, indent, _docs) do
    fields = Enum.map_intersperse(fields, ", ", &[&1.name, ": ", column_type(&1.type)])
    [indent, ".decl ", name, "(", fields, ")", mode(mode), "\n"]
  end

  defp statement(%IR.TypeDecl{name: name, type: {:union, _constructors}}, _id, _indent, _docs),
    do: unlowered!("`#{name}` is a union type")

  defp statement(%IR.TypeDecl{name: name, type: {:list, _element, _max}}, _id, _indent, _docs),
    do: unlowered!("`#{name}` is a list type")

  defp statement(%IR.TypeDecl{name: name, kind: :param}, _id, _indent, _docs),
    do: unlowered!("`#{name}` is a type parameter")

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

  defp statement(%IR.Init{name: name, bindings: [_ | _]}, _id, _indent, _docs),
    do: unlowered!("the instance `#{name}` gives its members relations")

  defp statement(%IR.Init{name: name, types: [_ | _]}, _id, _indent, _docs),
    do: unlowered!("the instance `#{name}` gives its component's type parameters types")

  defp statement(%IR.Init{name: name, component: component}, _id, indent, _docs),
    do: [indent, ".init ", name, " = ", component, "\n"]

  defp statement(%IR.Component{name: name, parent: parent, body: body}, id, indent, docs) do
    parent = if parent, do: [" : ", parent], else: []
    members = statements(Enum.with_index(body), id, indent <> "  ", docs)
    [indent, ".comp ", name, parent, " {\n", members, indent, "}\n"]
  end

  defp statement(%IR.Fact{relation: relation, args: args}, _id, indent, _docs),
    do: [indent, relation, "(", exprs(args), ").\n"]

  defp statement(%IR.Rule{heads: [head | _], tier: tier}, _id, _indent, _docs) when tier != 0,
    do: unlowered!("a rule of `#{head.relation}` is in tier #{tier} of a preference")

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

  # FlowLog's text spells no preference, no witness and no union value
  # or list.
  @spec unlowered!(String.t()) :: no_return()
  defp unlowered!(what) do
    raise ArgumentError,
          "#{what}, which FlowLog's text does not spell; lower the program first " <>
            "(`Herbrand.Pass.lower/3`)"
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
  defp column_type({:witness, _type}), do: unlowered!("a relation has a witness column")
  defp column_type(type), do: type(type)

  # Written as `number` and `symbol`, FlowLog's aliases of `int32` and
  # `string`, which is how rules spell them.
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
  defp expr(%IR.Call{name: "range"}), do: unlowered!("a rule holds a `range`")
  # The surface's word for a float's whole part is Elixir's; FlowLog's is `ftoi`.
  defp expr(%IR.Call{name: "trunc", args: args}), do: ["ftoi(", exprs(args), ")"]
  defp expr(%IR.Call{name: name, args: args}), do: [name, "(", exprs(args), ")"]
  defp expr(%IR.Tuple{elements: [element]}), do: ["(", expr(element), ",)"]
  defp expr(%IR.Tuple{elements: elements}), do: ["(", exprs(elements), ")"]
  defp expr(%IR.Cast{expr: expr, type: type}), do: ["as(", factor(expr), ", ", type(type), ")"]

  defp expr(%IR.Construct{constructor: name}),
    do: unlowered!("a rule holds the union value `:#{name}`")

  defp expr(%struct{}) when struct in [IR.Cons, IR.Nil], do: unlowered!("a rule holds a list")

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

  # FlowLog's text is UTF-8, and so is every string it holds.
  defp escape(<<byte, _rest::binary>>, _acc) do
    raise ArgumentError,
          "a string constant holds the byte #{byte} where no character of UTF-8 stands, " <>
            "and FlowLog's text spells none"
  end
end
