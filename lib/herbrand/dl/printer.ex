defmodule Herbrand.Dl.Printer.Error do
  @moduledoc """
  A file that cannot be written as a rule module: where, and why. Raised
  for a name Elixir cannot spell in its place, a shape the surface has no
  spelling for, and an atom whose declaration cannot be told.
  """

  defexception [:file, :line, :message]

  @type t :: %__MODULE__{file: Path.t() | nil, line: pos_integer() | nil, message: String.t()}

  @impl true
  def message(%__MODULE__{file: nil, message: message}), do: message
  def message(%__MODULE__{file: file, line: nil, message: message}), do: "#{file}: #{message}"

  def message(%__MODULE__{file: file, line: line, message: message}),
    do: "#{file}:#{line}: #{message}"
end

defmodule Herbrand.Dl.Printed do
  @moduledoc """
  One file written as a rule module.

    * `file` — the file it was read from;
    * `module` — the module's name;
    * `source` — the module's source, formatted;
    * `unit` — the IR the module answers as `__herbrand__(:ir)` once
      compiled: the file's statements, atoms named as written;
    * `docs` — what was written as `@doc`, by statement id: what the module
      answers as `__herbrand__(:docs)`;
    * `renamed` — the variables renamed because Elixir reserves their
      names, each as `{line, from, to}`. Renaming changes the IR, so a
      file with any does not link back to the program it was read from.

  Documented, not promised, as `Herbrand.Dl.Printer` is.
  """

  alias Herbrand.IR

  @enforce_keys [:file, :module, :source, :unit, :docs, :renamed]
  defstruct [:file, :module, :source, :unit, :docs, :renamed]

  @type t :: %__MODULE__{
          file: Path.t(),
          module: module(),
          source: String.t(),
          unit: IR.Program.t(),
          docs: %{IR.id() => String.t()},
          renamed: [{pos_integer(), String.t(), String.t()}]
        }
end

defmodule Herbrand.Dl.Printer do
  @moduledoc """
  Writes a `.dl` file as a rule module (`Herbrand.Rules`): one file, one
  module, each statement in its place.

  ## What changes

  An atom names its fields wherever its relation has more than three
  columns or the atom holds a wildcard, and the wildcards are then left
  out. Telling which needs the relation's declaration, which a fragment
  file does not hold, so every atom is resolved through the programs that
  include its file (`Herbrand.Program.declarations/1`). Two programs that
  resolve one atom to different fields are an error; a program in which
  the atom resolves to nothing (it includes a component, never makes an
  instance of it, and lacks what the component reads) defers to one in
  which it resolves.

  Consecutive facts of one relation become one `facts` table. An equality
  is written `=` when its left side is a variable or a tuple pattern and
  `==` otherwise.

  ## What is kept

  Every comment: the block that opens the file becomes the `@moduledoc`,
  the lines directly above a relation its `@doc`, and any other a `#`
  comment where it stood (one inside a rule, above the literal it was
  on or before). Blank lines between statements are kept as the formatter
  allows. The source is formatted with the statement macros left without
  parentheses (`Herbrand.Rules.locals_without_parens/0`).

  ## What cannot be written

  A name that is not an Elixir identifier in its place, a disjunction
  whose first alternative is itself a lone disjunction (Elixir reads
  `(a or b) or c` as `a or b or c`), the parts of FlowLog's grammar
  this printer does not write (floats, aggregates other than a count
  and a `sum`, `min` or `max` over a body, arithmetic beyond `+ - *`
  and the bit operations, directive parameters other than an output's
  file), and a type that lists members and is no subtype. Each raises
  `Herbrand.Dl.Printer.Error`. A variable named by a word Elixir
  reserves is renamed with a trailing `_` and reported.

  ## Stability

  Documented, not promised: what is printed follows `Herbrand.Rules`'
  surface. While Herbrand is 0.x a minor release may change it; a caller
  pins `~> 0.1.0` (see `Herbrand`, "What is promised").
  """

  alias Herbrand.Dl.Parsed
  alias Herbrand.Dl.Parser
  alias Herbrand.Dl.Printed
  alias Herbrand.Dl.Printer.Error
  alias Herbrand.IR
  alias Herbrand.Program

  @reserved ~w[true false nil when and or not in fn do end catch rescue after else]

  # The widest relation an atom reads by position.
  @positional_columns 3

  @line_length 98

  @types %{symbol: "symbol", int32: "number"}

  @compare_ops %{ne: "!=", lt: "<", le: "<=", gt: ">", ge: ">="}

  # Binding strength of the value operators, as Elixir groups them.
  @operators %{add: {"+", 2}, sub: {"-", 2}, mul: {"*", 3}}

  # The value operators a rule module writes as a call of two values.
  @bit_operators [:band, :bor, :bxor, :bshl, :bshr, :bshru]

  @typedoc "A file's atoms resolved: by statement id, then by reference, the relation's field names."
  @type declarations :: %{IR.id() => %{String.t() => [String.t()]}}

  @doc """
  Writes every `.dl` file under `root` as a module.

  ## Options

    * `:prefix` — required: the modules' namespace. `clientlib/calls.dl`
      under `MyApp.Rules` is `MyApp.Rules.Clientlib.Calls`.
    * `:programs` — the entry files atoms are resolved through, relative to
      `root`. By default, every file no other includes.
  """
  @spec print_tree(Path.t(), keyword()) :: [Printed.t()]
  def print_tree(root, opts) do
    root = Path.expand(root)
    prefix = Keyword.fetch!(opts, :prefix)
    files = root |> Path.join("**/*.dl") |> Path.wildcard() |> Enum.sort()
    units = Map.new(files, &{&1, Parser.parse_file!(&1, includes: :keep)})

    programs =
      case Keyword.fetch(opts, :programs) do
        {:ok, programs} -> Enum.map(programs, &Path.expand(&1, root))
        :error -> entries(units)
      end

    modules = modules(files, root, prefix)
    resolved = resolve(programs)

    parallel(files, fn file ->
      unit = Map.fetch!(units, file)

      print(unit,
        module: Map.fetch!(modules, file),
        declarations: declarations(unit, Map.get(resolved, file, %{})),
        include: fn spelled, line ->
          included = Path.expand(spelled, Path.dirname(file))

          case modules do
            %{^included => module} -> module
            _ -> fail(file, line, "includes #{spelled}, which is not a file under #{root}")
          end
        end
      )
    end)
  end

  # `fun` over each element at once. An element's failure is raised here,
  # in the caller, as it would be had the work been done in turn.
  defp parallel(elements, fun) do
    elements
    |> Task.async_stream(
      fn element ->
        try do
          {:ok, fun.(element)}
        rescue
          error -> {:raised, error, __STACKTRACE__}
        end
      end,
      timeout: :infinity
    )
    |> Enum.map(fn
      {:ok, {:ok, result}} -> result
      {:ok, {:raised, error, stacktrace}} -> reraise error, stacktrace
    end)
  end

  @doc """
  The module a file is written as: `prefix`, then the path's parts
  relative to the tree's root, each in CamelCase.
  """
  @spec module_name(module(), Path.t()) :: module()
  def module_name(prefix, relative) do
    parts = relative |> Path.rootname() |> Path.split() |> Enum.map(&Macro.camelize/1)
    Module.concat([prefix | parts])
  end

  @doc """
  Writes one file, read alone (`Herbrand.Dl.Parser` with `includes:
  :keep`), as a module.

  ## Options

    * `:module` — required: the module's name.
    * `:declarations` — the file's atoms resolved (`t:declarations/0`).
      Without it atoms are written as they are, which is right for IR
      that already names its fields (a compiled module's).
    * `:include` — a function from an included file's path as spelled, and
      the line of its directive, to its module's name. Needed when the
      file includes others by path.
  """
  @spec print(Parsed.t(), keyword()) :: Printed.t()
  def print(%Parsed{program: %IR.Program{statements: statements}} = parsed, opts) do
    module = Keyword.fetch!(opts, :module)
    file = List.first(parsed.files)

    ctx = %{
      file: file,
      parsed: parsed,
      declarations: Keyword.get(opts, :declarations),
      include: Keyword.get(opts, :include)
    }

    {moduledoc, header_end} = header(parsed.comments)
    last = parsed.comments |> Map.keys() |> Enum.max(fn -> 0 end)
    out = block(statements, [], header_end, last, ctx)

    text = [
      ["defmodule ", inspect(module), " do\n"],
      if(moduledoc, do: [attribute("@moduledoc", moduledoc), "\n"], else: []),
      "use Herbrand.Rules\n\n",
      out.text,
      "end\n"
    ]

    %Printed{
      file: file,
      module: module,
      source: format(text, file),
      unit: %IR.Program{statements: out.statements},
      docs: out.docs,
      renamed: out.renamed
    }
  end

  @doc """
  Writes program text as a module, resolving its atoms within itself:
  what it includes is named and not read. Takes `print/2`'s `:module`
  and `:include`, and `:file` as `Herbrand.Dl.Parser.parse_string!/2`
  does.
  """
  @spec print_string(String.t(), keyword()) :: Printed.t()
  def print_string(source, opts) do
    parsed = Parser.parse_string!(source, Keyword.take(opts, [:file]) ++ [includes: :keep])

    # What the text includes is named and not read, so it declares
    # nothing here. A type of no name stands where each include stood,
    # so that every statement keeps its id.
    alone =
      Enum.map(parsed.program.statements, fn
        %IR.Include{} -> %IR.TypeDecl{name: "", kind: :alias, type: :symbol}
        statement -> statement
      end)

    declarations =
      for {id, names} <- Program.declarations(%IR.Program{statements: alone}), into: %{} do
        {id,
         for({name, {:ok, fields}} <- names, into: %{}, do: {name, Enum.map(fields, & &1.name)})}
      end

    print(parsed,
      module: Keyword.fetch!(opts, :module),
      declarations: declarations,
      include: Keyword.get(opts, :include)
    )
  end

  defp format(text, file), do: text |> IO.iodata_to_binary() |> format(file, 4)

  # The formatter does not always settle in one pass (a keyword option
  # after a broken call moves on the second), so it is run until it does.
  defp format(text, file, passes) do
    formatted =
      text
      |> Code.format_string!(
        locals_without_parens: Herbrand.Rules.locals_without_parens(),
        line_length: @line_length
      )
      |> IO.iodata_to_binary()
      |> Kernel.<>("\n")

    cond do
      formatted == text -> formatted
      passes > 0 -> format(formatted, file, passes - 1)
      true -> fail(file, nil, "the formatter does not settle on the module written")
    end
  rescue
    error in [SyntaxError, TokenMissingError, MismatchedDelimiterError] ->
      reraise Error,
              [
                file: file,
                message: "the module written is not Elixir: #{Exception.message(error)}"
              ],
              __STACKTRACE__
  end

  # ---------------------------------------------------------------------------
  # The tree: entry programs, module names, and what each atom resolves to
  # ---------------------------------------------------------------------------

  defp entries(units) do
    included =
      for {file, parsed} <- units,
          %IR.Include{unit: spelled} <- parsed.program.statements,
          into: MapSet.new(),
          do: Path.expand(spelled, Path.dirname(file))

    units |> Map.keys() |> Enum.reject(&MapSet.member?(included, &1)) |> Enum.sort()
  end

  defp modules(files, root, prefix) do
    Enum.reduce(files, %{}, fn file, acc ->
      module = module_name(prefix, Path.relative_to(file, root))

      case Enum.find(acc, fn {_file, taken} -> taken == module end) do
        nil -> Map.put(acc, file, module)
        {other, _} -> fail(file, nil, "would be #{inspect(module)}, as #{other} is")
      end
    end)
  end

  # Every statement's references as each program resolves them, by file
  # and the statement's position there.
  defp resolve(programs) do
    programs
    |> parallel(fn program ->
      parsed = Parser.parse_file!(program)

      for {id, names} <- Program.declarations(parsed.program) do
        %IR.Span{file: file, line: line, column: column} = Map.fetch!(parsed.spans, id)
        {file, {line, column}, names, program}
      end
    end)
    |> Enum.reduce(%{}, fn rows, acc ->
      Enum.reduce(rows, acc, fn {file, at, names, program}, acc ->
        seen = get_in(acc, [file, at]) || %{}

        merged =
          Enum.reduce(names, seen, fn {name, found}, seen ->
            found = fields(found)

            case seen do
              %{^name => {^found, _program}} ->
                seen

              # A program that includes a component and never instantiates
              # it may lack what the component reads; one that does
              # instantiate it says what that is.
              %{^name => {{:ok, _}, _program}} when found == :undeclared ->
                seen

              %{^name => {:undeclared, _program}} ->
                Map.put(seen, name, {found, program})

              %{^name => {other, first}} ->
                fail(
                  file,
                  elem(at, 0),
                  "`#{name}` is #{describe(other)} in #{first} and #{describe(found)} in #{program}; " <>
                    "its arguments cannot be named one way"
                )

              _ ->
                Map.put(seen, name, {found, program})
            end
          end)

        Map.update(acc, file, %{at => merged}, &Map.put(&1, at, merged))
      end)
    end)
  end

  defp fields({:ok, fields}), do: {:ok, Enum.map(fields, & &1.name)}
  defp fields(other), do: other

  defp describe({:ok, names}), do: "a relation of (#{Enum.join(names, ", ")})"
  defp describe(:undeclared), do: "undeclared"
  defp describe(:ambiguous), do: "ambiguous between instances"

  # The file's own statement ids, each with what its position resolved to.
  defp declarations(%Parsed{spans: spans}, resolved) do
    for {id, %IR.Span{line: line, column: column}} <- spans,
        names = resolved[{line, column}],
        into: %{} do
      {id, for({name, {{:ok, fields}, _program}} <- names, into: %{}, do: {name, fields})}
    end
  end

  # ---------------------------------------------------------------------------
  # Layout: comments and blank lines, from the lines statements stand on
  # ---------------------------------------------------------------------------

  # The comment block that opens the file, and the line it ends on.
  defp header(comments), do: header(comments, 1, [])

  defp header(comments, line, acc) do
    case comments do
      %{^line => {:own, text}} -> header(comments, line + 1, [text | acc])
      _ when acc == [] -> {nil, 0}
      _ -> {acc |> Enum.reverse() |> Enum.join("\n"), line - 1}
    end
  end

  # The statements of the file or of a component, which opened on line
  # `opened` and whose last comment can be on line `closed`.
  defp block(statements, prefix, opened, closed, ctx) do
    entries =
      for {statement, index} <- Enum.with_index(statements) do
        id = prefix ++ [index]

        %{
          statement: statement,
          id: id,
          start: start(ctx, id),
          stop: Map.get(ctx.parsed.ends, id) || start(ctx, id)
        }
      end

    out = %{text: [], statements: [], docs: %{}, renamed: [], line: opened}
    out = entries |> runs() |> Enum.reduce(out, &group(&1, &2, ctx))

    %{
      out
      | text: [
          Enum.reverse(out.text),
          between(out.line + 1, closed, ctx, [:own, :trailing, :blank])
        ],
        statements: Enum.reverse(out.statements)
    }
  end

  defp start(ctx, id) do
    case ctx.parsed.spans do
      %{^id => %IR.Span{line: line}} -> line
      _ -> fail(ctx.file, nil, "the statement at #{inspect(id)} has no span")
    end
  end

  # Consecutive facts of one relation, nothing between them, are one run.
  defp runs([]), do: []

  defp runs([%{statement: %IR.Fact{relation: relation, args: args}} = first | rest])
       when is_list(args) do
    if String.contains?(relation, ".") do
      [[first] | runs(rest)]
    else
      {run, rest} = run(rest, relation, first.stop, [first])
      [run | runs(rest)]
    end
  end

  # An input's declaration and the directive right after it are one run:
  # the surface declares an input in one statement.
  defp runs([
         %{statement: %IR.Relation{name: name, mode: :mutable}} = declared,
         %{statement: %IR.Input{relation: name, params: []}} = input | rest
       ]),
       do: [[Map.put(declared, :input?, true), input] | runs(rest)]

  defp runs([entry | rest]), do: [[entry] | runs(rest)]

  defp run(
         [%{statement: %IR.Fact{relation: relation, args: args}} = next | rest],
         relation,
         stop,
         acc
       )
       when is_list(args) and next.start <= stop + 1,
       do: run(rest, relation, next.stop, [next | acc])

  defp run(rest, _relation, _stop, acc), do: {Enum.reverse(acc), rest}

  defp group([%{statement: %IR.Fact{relation: relation}} = first, _ | _] = run, out, ctx) do
    name(ctx, first.start, relation, "a relation")

    rows =
      Enum.map(run, fn entry ->
        row = [
          "{",
          Enum.map_intersperse(entry.statement.args, ", ", &expr(&1, 0, ctx, entry.start)),
          "}"
        ]

        {between(entry.start, entry.stop, ctx, [:trailing]), row}
      end)

    # A comment takes a line, and then so does every row; without one the
    # formatter breaks the table only when it is too long.
    table =
      if Enum.all?(rows, fn {comments, _row} -> IO.iodata_length(comments) == 0 end),
        do: Enum.map_intersperse(rows, ", ", &elem(&1, 1)),
        else: ["\n", Enum.map(rows, fn {comments, row} -> [comments, row, ",\n"] end)]

    text = [
      between(out.line + 1, first.start - 1, ctx, [:own, :blank]),
      ["facts ", relation, ": [", table, "]\n"]
    ]

    %{
      out
      | text: [text | out.text],
        statements: Enum.reverse(Enum.map(run, & &1.statement), out.statements),
        line: List.last(run).stop
    }
  end

  defp group(
         [%{statement: %IR.Relation{}} = declared, %{statement: %IR.Input{} = input} = directive],
         out,
         ctx
       ) do
    out = group([declared], out, ctx)

    # What stood between the two and beside the directive is kept below
    # the declaration.
    text = between(out.line + 1, directive.stop, ctx, [:own, :trailing])

    %{
      out
      | text: [text | out.text],
        statements: [input | out.statements],
        line: directive.stop
    }
  end

  defp group([entry], out, ctx) do
    %{statement: statement, id: id, start: start, stop: stop} = entry

    doc =
      with %IR.Relation{} <- statement,
           %{^id => doc} <- ctx.parsed.docs,
           true <- start - length(String.split(doc, "\n")) > out.line do
        doc
      else
        _ -> nil
      end

    gap_end = if doc, do: start - length(String.split(doc, "\n")) - 1, else: start - 1

    {statement, text, renamed, member_docs} =
      case statement(statement, entry, ctx) do
        {statement, text, renamed} -> {statement, text, renamed, %{}}
        with_docs -> with_docs
      end

    inner =
      case statement do
        %IR.Rule{} -> []
        %IR.Component{} -> between(start, start, ctx, [:trailing])
        _ -> between(start, stop, ctx, [:own, :trailing])
      end

    text = [
      between(out.line + 1, gap_end, ctx, [:own, :blank]),
      inner,
      if(doc, do: attribute("@doc", doc), else: []),
      text
    ]

    %{
      out
      | text: [text | out.text],
        statements: [statement | out.statements],
        docs: Map.merge(if(doc, do: Map.put(out.docs, id, doc), else: out.docs), member_docs),
        renamed: out.renamed ++ renamed,
        line: stop
    }
  end

  # The comments on lines `from..to`, of the given kinds, and with
  # `:blank` a blank line for each line that holds nothing.
  defp between(from, to, _ctx, _kinds) when from > to, do: []

  defp between(from, to, ctx, kinds) do
    Enum.map(from..to, fn line ->
      case ctx.parsed.comments do
        %{^line => {kind, text}} -> if kind in kinds, do: comment(text), else: []
        _ -> if :blank in kinds, do: "\n", else: []
      end
    end)
  end

  defp comment(""), do: "#\n"
  defp comment(text), do: ["# ", text, "\n"]

  defp attribute(name, text) do
    if String.contains?(text, "\n") do
      body =
        text
        |> String.replace("\\", "\\\\")
        |> String.replace("\#{", "\\\#{")
        |> String.replace(~s("""), ~s(\\"""))

      [name, ~s( """\n), body, ~s(\n"""\n)]
    else
      [name, " ", inspect(text, binaries: :as_strings), "\n"]
    end
  end

  # ---------------------------------------------------------------------------
  # Statements: `{the statement as the module will hold it, text, renames}`
  # ---------------------------------------------------------------------------

  defp statement(%IR.Include{unit: unit} = include, entry, ctx) do
    module =
      cond do
        is_atom(unit) ->
          unit

        ctx.include ->
          ctx.include.(unit, entry.start)

        true ->
          fail(
            ctx.file,
            entry.start,
            "includes #{unit}, and no `:include` option names its module"
          )
      end

    {%{include | unit: module}, ["include ", inspect(module), "\n"], []}
  end

  defp statement(%IR.Relation{name: name, fields: fields, mode: mode} = relation, entry, ctx) do
    name(ctx, entry.start, name, "a relation")

    columns =
      Enum.map_intersperse(fields, ", ", fn %IR.Field{name: field, type: type} ->
        [field(ctx, entry.start, field), ": ", column_type(type, ctx, entry.start)]
      end)

    word =
      case mode do
        nil ->
          "relation "

        :mutable ->
          if not Map.get(entry, :input?, false) do
            fail(
              ctx.file,
              entry.start,
              "`#{name}` is declared `mutable`, and its `.input` does not follow its " <>
                "declaration at once: the surface declares an input in one statement " <>
                "(`input #{name}(...)`)"
            )
          end

          "input "

        other ->
          fail(
            ctx.file,
            entry.start,
            "`#{name}` is declared `#{other}`, which the surface does not spell: an input " <>
              "is `mutable`"
          )
      end

    library = if relation.library, do: ", library: true", else: []
    shared = if relation.shared, do: ", shared: true", else: []

    prefer =
      case relation.prefer do
        nil -> []
        by -> [", prefer: [by: [", Enum.map_intersperse(by, ", ", &[":", &1]), "]]"]
      end

    inline = if relation.inline, do: ", inline: true", else: []

    demand =
      case relation.demand do
        nil -> []
        {asked, key} -> [", demand: ", asked, "(", Enum.intersperse(key, ", "), ")"]
      end

    {relation,
     [
       [word, name, "(", columns, ")", library, shared, inline, prefer],
       [demand, "\n"]
     ], []}
  end

  # A declaration is written with all it holds: a closed type's members,
  # a sealed one's makers and a bounded one's limit are the checker's
  # and the solve's, and a type printed without them is another type.
  defp statement(%IR.TypeDecl{name: name, kind: :param, type: default} = decl, entry, ctx) do
    default = if default, do: [", default: ", type(default, ctx, entry.start)], else: []
    {decl, ["type ", type_name(name, ctx, entry.start), default, "\n"], []}
  end

  defp statement(%IR.TypeDecl{name: name, kind: kind, type: type} = decl, entry, ctx) do
    type =
      case {kind, decl.members} do
        {:subtype, [_ | _] = members} ->
          ["one_of(", Enum.map_intersperse(members, ", ", &string/1), ")"]

        {:alias, nil} ->
          type(type, ctx, entry.start)

        {:subtype, nil} ->
          ["subtype(", type(type, ctx, entry.start), ")"]

        _other ->
          fail(
            ctx.file,
            entry.start,
            "the type `#{name}` lists members and is no subtype, which the surface does not spell"
          )
      end

    makers =
      case decl.made_by do
        nil ->
          []

        relations ->
          [
            ", made_by: [",
            Enum.map_intersperse(relations, ", ", &reference(ctx, entry.start, &1)),
            "]"
          ]
      end

    bound = if decl.bound, do: [", bound: ", Integer.to_string(decl.bound)], else: []

    {decl, ["type ", type_name(name, ctx, entry.start), " :: ", type, makers, bound, "\n"], []}
  end

  defp statement(%IR.Input{relation: relation, params: []}, entry, ctx),
    do:
      fail(
        ctx.file,
        entry.start,
        "the `.input` of `#{relation}` does not follow the relation's `mutable` declaration " <>
          "at once: the surface declares an input in one statement (`input #{relation}(...)`)"
      )

  defp statement(%IR.Input{relation: relation}, entry, ctx),
    do:
      fail(
        ctx.file,
        entry.start,
        "the input `#{relation}` has parameters, which the surface does not spell"
      )

  defp statement(%IR.Output{relation: relation, params: params} = output, entry, ctx) do
    file =
      case params do
        [] ->
          []

        [{"filename", file}] ->
          [", file: ", string(file)]

        _ ->
          fail(
            ctx.file,
            entry.start,
            "the output `#{relation}` has parameters other than `filename`"
          )
      end

    {output, ["output ", reference(ctx, entry.start, relation), file, "\n"], []}
  end

  defp statement(%IR.Limit{relation: relation, rows: rows} = limit, entry, ctx) do
    {limit,
     ["limit ", reference(ctx, entry.start, relation), ", ", Integer.to_string(rows), "\n"], []}
  end

  defp statement(%IR.Init{name: name, component: component} = init, entry, ctx) do
    text = [
      "instance ",
      name(ctx, entry.start, name, "an instance"),
      " = ",
      component_name(component, ctx, entry.start),
      case init.types do
        [] ->
          []

        types ->
          given =
            Enum.map_intersperse(types, ", ", fn {parameter, type} ->
              [parameter, ": ", type(type, ctx, entry.start)]
            end)

          ["[", given, "]"]
      end,
      for {member, relation} <- init.bindings do
        [", ", member, ": ", reference(ctx, entry.start, relation)]
      end,
      "\n"
    ]

    {init, text, []}
  end

  defp statement(%IR.Component{name: name, parent: parent, body: body} = component, entry, ctx) do
    out = block(body, entry.id, entry.start, entry.stop, ctx)
    extends = if parent, do: [", extends: ", component_name(parent, ctx, entry.start)], else: []

    text = [
      "component ",
      component_name(name, ctx, entry.start),
      extends,
      " do\n",
      out.text,
      "end\n"
    ]

    {%{component | body: out.statements}, text, out.renamed, out.docs}
  end

  defp statement(%IR.Fact{relation: relation, args: args} = fact, entry, ctx) do
    args = named(relation, args, :fact, entry, ctx)
    fact = %{fact | args: args}

    {fact,
     [
       "fact ",
       reference(ctx, entry.start, relation),
       "(",
       arguments(args, ctx, entry.start),
       ")\n"
     ], []}
  end

  defp statement(%IR.Rule{} = rule, entry, ctx) do
    {rule, renamed} = rename(rule, entry.start)

    heads = Enum.map(rule.heads, &%{&1 | args: named(&1.relation, &1.args, :head, entry, ctx)})
    body = Enum.map(rule.body, &surface(&1, entry, ctx))
    rule = %{rule | heads: heads, body: body}

    head_text =
      case Enum.map(heads, &atom(&1, ctx, entry.start)) do
        [one] -> one
        several -> ["[", Enum.intersperse(several, ", "), "]"]
      end

    comments = literal_comments(entry, length(body), ctx)
    lines = Enum.map(body, &literal(&1, :line, ctx, entry.start))
    extends = if rule.derives_input, do: ", derives_input: true", else: []
    tier = if rule.tier == 0, do: [], else: [", tier: ", Integer.to_string(rule.tier)]
    head_text = [head_text, extends, tier]
    oneline = IO.iodata_to_binary(["rule ", head_text, ", do: ", lines])

    text =
      if comments == %{} and match?([%struct{}] when struct in [IR.Atom, IR.Not], body) and
           String.length(oneline) + 2 * length(entry.id) <= @line_length do
        [oneline, "\n"]
      else
        literals =
          lines
          |> Enum.with_index()
          |> Enum.map(fn {line, index} -> [Map.get(comments, index, []), line, "\n"] end)

        ["rule ", head_text, " do\n", literals, "end\n"]
      end

    {rule, text, renamed}
  end

  # The comments inside a rule, by the index of the body literal each is
  # written above: one on a literal's line or before it goes above that
  # literal, and one after the last literal's first line above the last.
  defp literal_comments(entry, count, ctx) do
    starts =
      for index <- 0..(count - 1)//1 do
        case ctx.parsed.spans[entry.id ++ [{:body, index}]] do
          %IR.Span{line: line} -> line
          nil -> entry.start
        end
      end

    Enum.reduce(entry.start..entry.stop//1, %{}, fn line, acc ->
      case ctx.parsed.comments do
        %{^line => {kind, text}} ->
          on_or_before = starts |> Enum.take_while(&(&1 <= line)) |> length()

          index =
            case kind do
              :trailing -> max(on_or_before - 1, 0)
              :own -> min(on_or_before, count - 1)
            end

          Map.update(acc, index, [comment(text)], &(&1 ++ [comment(text)]))

        _ ->
          acc
      end
    end)
  end

  # ---------------------------------------------------------------------------
  # Naming fields
  # ---------------------------------------------------------------------------

  defp surface(%IR.Atom{relation: relation, args: args} = atom, entry, ctx),
    do: %{atom | args: named(relation, args, :body, entry, ctx)}

  defp surface(%IR.Not{literal: literal} = negation, entry, ctx),
    do: %{negation | literal: surface(literal, entry, ctx)}

  defp surface(%IR.StringConstraint{left: left, right: right} = constraint, entry, ctx),
    do: %{
      constraint
      | left: surface_expr(left, entry, ctx),
        right: surface_expr(right, entry, ctx)
    }

  defp surface(%IR.Compare{left: left, right: right} = compare, entry, ctx),
    do: %{compare | left: surface_expr(left, entry, ctx), right: surface_expr(right, entry, ctx)}

  defp surface(%IR.Or{alternatives: alternatives} = disjunction, entry, ctx) do
    alternatives =
      Enum.map(alternatives, fn literals -> Enum.map(literals, &surface(&1, entry, ctx)) end)

    %{disjunction | alternatives: alternatives}
  end

  defp surface_expr(%IR.Aggregate{target: target, body: body} = aggregate, entry, ctx) do
    body = Enum.map(body, &surface(&1, entry, ctx))
    %{aggregate | target: target && surface_expr(target, entry, ctx), body: body}
  end

  defp surface_expr(%IR.BinOp{left: left, right: right} = op, entry, ctx),
    do: %{op | left: surface_expr(left, entry, ctx), right: surface_expr(right, entry, ctx)}

  defp surface_expr(%IR.Call{args: args} = call, entry, ctx),
    do: %{call | args: Enum.map(args, &surface_expr(&1, entry, ctx))}

  defp surface_expr(%IR.Tuple{elements: elements} = tuple, entry, ctx),
    do: %{tuple | elements: Enum.map(elements, &surface_expr(&1, entry, ctx))}

  defp surface_expr(other, _entry, _ctx), do: other

  # An atom's arguments as the module will write them. Arguments already
  # named, and any without declarations to go by, stay as they are.
  defp named(_relation, {:named, _} = args, _role, _entry, _ctx), do: args
  defp named(_relation, args, _role, _entry, %{declarations: nil}), do: args

  defp named(relation, args, role, entry, ctx) do
    fields =
      case ctx.declarations[entry.id] do
        %{^relation => fields} ->
          fields

        _ ->
          fail(
            ctx.file,
            entry.start,
            "`#{relation}` resolves to no declaration in any program given"
          )
      end

    if length(fields) != length(args) do
      fail(
        ctx.file,
        entry.start,
        "`#{relation}` has #{length(fields)} fields (#{Enum.join(fields, ", ")}) and is given #{length(args)} arguments"
      )
    end

    wildcard? = Enum.any?(args, &match?(%IR.Wildcard{}, &1))
    # An atom of no arguments reads no field, whatever the relation's width.
    nullary? = args == []

    cond do
      wildcard? and role != :body ->
        fail(ctx.file, entry.start, "`#{relation}` holds `_` where every field is given")

      nullary? or wildcard? or length(fields) > @positional_columns ->
        {:named,
         for(
           {field, arg} <- Enum.zip(fields, args),
           not match?(%IR.Wildcard{}, arg),
           do: {field, arg}
         )}

      true ->
        args
    end
  end

  # ---------------------------------------------------------------------------
  # Variables Elixir reserves
  # ---------------------------------------------------------------------------

  defp rename(%IR.Rule{} = rule, line) do
    names = rule |> vars([]) |> Enum.uniq()

    renames =
      for name <- names, name in @reserved, into: %{} do
        {name, fresh(name <> "_", names)}
      end

    if renames == %{} do
      {rule, []}
    else
      {replace(rule, renames), for({from, to} <- Enum.sort(renames), do: {line, from, to})}
    end
  end

  defp fresh(name, taken), do: if(name in taken, do: fresh(name <> "_", taken), else: name)

  defp vars(%IR.Var{name: name}, acc), do: [name | acc]
  defp vars(%_{} = node, acc), do: node |> Map.from_struct() |> Map.values() |> vars(acc)
  defp vars(list, acc) when is_list(list), do: Enum.reduce(list, acc, &vars/2)
  defp vars(tuple, acc) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> vars(acc)
  defp vars(_other, acc), do: acc

  defp replace(%IR.Var{name: name} = var, renames),
    do: %{var | name: Map.get(renames, name, name)}

  defp replace(%struct{} = node, renames) do
    fields = for {key, value} <- Map.from_struct(node), do: {key, replace(value, renames)}
    struct!(struct, fields)
  end

  defp replace(list, renames) when is_list(list), do: Enum.map(list, &replace(&1, renames))

  defp replace(tuple, renames) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> replace(renames) |> List.to_tuple()

  defp replace(other, _renames), do: other

  # ---------------------------------------------------------------------------
  # Literals
  # ---------------------------------------------------------------------------

  # A literal on a line of its own (`:line`), or inside `and`/`or`
  # (`:group`), where Elixir's `=` and a nested disjunction need
  # parentheses.
  # A string test as the surface spells it: the text first.
  defp surface_test(:match), do: "matches?"
  defp surface_test(:contains), do: "contains?"

  defp literal(%IR.Atom{} = atom, _where, ctx, line), do: atom(atom, ctx, line)

  defp literal(%IR.Not{literal: literal}, _where, ctx, line),
    do: ["not ", literal(literal, :group, ctx, line)]

  defp literal(%IR.StringConstraint{op: op, left: left, right: right}, _where, ctx, line),
    do: [surface_test(op), "(", expr(right, 0, ctx, line), ", ", expr(left, 0, ctx, line), ")"]

  defp literal(%IR.Compare{op: :eq, left: left, right: right}, where, ctx, line) do
    binds? = match?(%struct{} when struct in [IR.Var, IR.Tuple], left)
    op = if binds?, do: " = ", else: " == "
    text = [expr(left, 0, ctx, line), op, expr(right, 0, ctx, line)]
    if binds? and where == :group, do: ["(", text, ")"], else: text
  end

  defp literal(%IR.Compare{op: op, left: left, right: right}, _where, ctx, line),
    do: [
      expr(left, 0, ctx, line),
      " ",
      Map.fetch!(@compare_ops, op),
      " ",
      expr(right, 0, ctx, line)
    ]

  defp literal(%IR.Or{alternatives: [[%IR.Or{}] | _]}, _where, ctx, line) do
    fail(
      ctx.file,
      line,
      "a disjunction's first alternative is a lone disjunction, which Elixir reads as part of the outer one"
    )
  end

  defp literal(%IR.Or{alternatives: alternatives}, where, ctx, line) do
    text =
      Enum.map_intersperse(alternatives, " or ", fn
        [%IR.Or{} = nested] ->
          literal(nested, :group, ctx, line)

        [one] ->
          literal(one, :group, ctx, line)

        several ->
          ["(", Enum.map_intersperse(several, " and ", &literal(&1, :group, ctx, line)), ")"]
      end)

    if where == :group, do: ["(", text, ")"], else: text
  end

  defp atom(%IR.Atom{relation: relation, args: args}, ctx, line),
    do: [reference(ctx, line, relation), "(", arguments(args, ctx, line), ")"]

  defp arguments({:named, named}, ctx, line) do
    Enum.map_intersperse(named, ", ", fn {field, value} ->
      [field(ctx, line, field), ": ", expr(value, 0, ctx, line)]
    end)
  end

  defp arguments(args, ctx, line), do: Enum.map_intersperse(args, ", ", &expr(&1, 0, ctx, line))

  # ---------------------------------------------------------------------------
  # Values
  # ---------------------------------------------------------------------------

  # A value where nothing binding more loosely than `floor` may stand
  # bare. `<>` binds loosest and groups from the right; `+ - *` group from
  # the left.
  defp expr(%IR.Var{name: name}, _floor, ctx, line) do
    if name in @reserved or not identifier?(name),
      do: fail(ctx.file, line, "`#{name}` is not a name an Elixir variable can have"),
      else: name
  end

  defp expr(%IR.Wildcard{}, _floor, _ctx, _line), do: "_"
  defp expr(%IR.Int{value: value}, _floor, _ctx, _line), do: Integer.to_string(value)
  defp expr(%IR.Str{value: value}, _floor, _ctx, _line), do: string(value)
  defp expr(%IR.Bool{value: value}, _floor, _ctx, _line), do: Atom.to_string(value)

  defp expr(%IR.Tuple{elements: elements}, _floor, ctx, line),
    do: ["{", Enum.map_intersperse(elements, ", ", &expr(&1, 0, ctx, line)), "}"]

  defp expr(%IR.Call{name: "cat", args: [left, right]}, floor, ctx, line),
    do: grouped([expr(left, 2, ctx, line), " <> ", expr(right, 1, ctx, line)], 1, floor)

  defp expr(%IR.Call{name: name, args: args}, _floor, ctx, line) do
    if name in @reserved or name in ["count", "match", "contains"] or not identifier?(name),
      do:
        fail(
          ctx.file,
          line,
          "the function `#{name}` cannot be written as a call in a rule module"
        )

    [name, "(", Enum.map_intersperse(args, ", ", &expr(&1, 0, ctx, line)), ")"]
  end

  defp expr(%IR.BinOp{op: op, left: left, right: right}, floor, ctx, line)
       when is_map_key(@operators, op) do
    {spelling, strength} = Map.fetch!(@operators, op)

    text = [
      expr(left, strength, ctx, line),
      " ",
      spelling,
      " ",
      expr(right, strength + 1, ctx, line)
    ]

    grouped(text, strength, floor)
  end

  # A bit operation is a function of two values in a rule module, by
  # FlowLog's own word for it (`Herbrand.Rules`, "Expressions").
  defp expr(%IR.BinOp{op: op, left: left, right: right}, _floor, ctx, line)
       when op in @bit_operators do
    [Atom.to_string(op), "(", expr(left, 0, ctx, line), ", ", expr(right, 0, ctx, line), ")"]
  end

  defp expr(%IR.Aggregate{op: :count, target: nil, body: [%IR.Atom{} = atom]}, _floor, ctx, line),
    do: ["count(", atom(atom, ctx, line), ")"]

  # An aggregate over a body of several literals, and a sum, a mean, a
  # least or a greatest, as a rule module writes them: `count(a and b)`,
  # `min(x, over: a and x > 0)`.
  defp expr(%IR.Aggregate{op: :count, target: nil, body: [_, _ | _] = body}, _floor, ctx, line),
    do: ["count(", over(body, ctx, line), ")"]

  defp expr(%IR.Aggregate{op: op, target: target, body: [_ | _] = body}, _floor, ctx, line)
       when op in [:sum, :mean, :min, :max] and target != nil do
    [Atom.to_string(op), "(", expr(target, 0, ctx, line), ", over: ", over(body, ctx, line), ")"]
  end

  defp expr(%IR.Cast{expr: inner, type: type}, _floor, ctx, line),
    do: ["as(", expr(inner, 0, ctx, line), ", ", type(type, ctx, line), ")"]

  defp expr(%struct{}, _floor, ctx, line) do
    what = struct |> Module.split() |> List.last()
    # A rule module spells each of these: it is this printer that does
    # not write them yet.
    fail(
      ctx.file,
      line,
      "the printer does not write this #{what} yet, which a rule module spells: write " <>
        "the statement by hand (`Herbrand.Rules`, \"Expressions\")"
    )
  end

  defp over(body, ctx, line),
    do: Enum.map_intersperse(body, " and ", &literal(&1, :group, ctx, line))

  defp grouped(text, strength, floor), do: if(strength < floor, do: ["(", text, ")"], else: text)

  defp string(value), do: inspect(value, binaries: :as_strings)

  # ---------------------------------------------------------------------------
  # Names and types
  # ---------------------------------------------------------------------------

  defp identifier?(name), do: name =~ ~r/^[a-z][A-Za-z0-9_]*$/

  # A relation reference, each segment a name Elixir can call.
  defp reference(ctx, line, relation) do
    for segment <- String.split(relation, "."), do: name(ctx, line, segment, "a relation")
    relation
  end

  defp name(ctx, line, name, what) do
    if name in @reserved or not identifier?(name),
      do: fail(ctx.file, line, "`#{name}` cannot be written as #{what}'s name in a rule module"),
      else: name
  end

  # A keyword key may be a reserved word.
  defp field(ctx, line, name) do
    if identifier?(name),
      do: name,
      else: fail(ctx.file, line, "`#{name}` cannot be written as a field's name in a rule module")
  end

  defp component_name(name, ctx, line) do
    if name =~ ~r/^[A-Z][A-Za-z0-9_]*$/,
      do: name,
      else: fail(ctx.file, line, "the component `#{name}` is not named as an Elixir module is")
  end

  defp type_name(name, ctx, line) do
    cond do
      name =~ ~r/^[A-Z][A-Za-z0-9_]*$/ -> name
      identifier?(name) and name not in @reserved -> name
      true -> fail(ctx.file, line, "the type `#{name}` cannot be written in a rule module")
    end
  end

  defp column_type({lattice, type}, ctx, line) when lattice in [:min, :max],
    do: [Atom.to_string(lattice), "(", type(type, ctx, line), ")"]

  defp column_type({:witness, type}, ctx, line), do: ["witness(", type(type, ctx, line), ")"]
  defp column_type(type, ctx, line), do: type(type, ctx, line)

  defp type({:named, name}, ctx, line), do: type_name(name, ctx, line)

  defp type({:tuple, fields}, ctx, line) do
    fields =
      Enum.map_intersperse(fields, ", ", fn {name, type} ->
        [field(ctx, line, name), ": ", type(type, ctx, line)]
      end)

    ["record(", fields, ")"]
  end

  defp type({:union, constructors}, ctx, line) do
    Enum.map_intersperse(constructors, " | ", fn {constructor, fields} ->
      fields =
        Enum.map_intersperse(fields, ", ", fn {name, type} ->
          [field(ctx, line, name), ": ", type(type, ctx, line)]
        end)

      [name(ctx, line, constructor, "a constructor"), "(", fields, ")"]
    end)
  end

  defp type({:list, element, nil}, ctx, line), do: ["list(", type(element, ctx, line), ")"]

  defp type({:list, element, max}, ctx, line) when is_integer(max),
    do: ["list(", type(element, ctx, line), ", max: ", Integer.to_string(max), ")"]

  defp type(primitive, _ctx, _line) when is_atom(primitive),
    do: Map.get(@types, primitive, Atom.to_string(primitive))

  defp type(other, ctx, line),
    do: fail(ctx.file, line, "the type `#{inspect(other)}` cannot be written in a rule module")

  @spec fail(Path.t() | nil, pos_integer() | nil, String.t()) :: no_return()
  defp fail(file, line, message), do: raise(Error, file: file, line: line, message: message)
end
