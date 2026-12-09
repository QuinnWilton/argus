defmodule Herbrand.Dl.Parsed do
  @moduledoc """
  A parsed program: its IR, and beside it what the IR leaves out.

    * `spans` — where each statement, rule head and body literal starts,
      by node id (`t:Herbrand.IR.id/0`);
    * `docs` — the comment lines that stand directly above a statement, by
      the statement's id, joined by newlines and without their markers;
    * `files` — the files read, as absolute paths in the order first met:
      the program itself, then each included file, depth first;
    * `ends` — the line each statement's last token is on, by the
      statement's id;
    * `comments` — when one file is read alone (`includes: :keep`), every
      comment of it by line, without its marker: `{:own, text}` for one
      that stands alone on its line and `{:trailing, text}` for one that
      follows a token. Empty for a whole program.

  Documented, not promised, as `Herbrand.Dl.Parser` is.
  """

  alias Herbrand.IR

  @enforce_keys [:program, :spans, :docs, :files]
  defstruct [:program, :spans, :docs, :files, ends: %{}, comments: %{}]

  @type t :: %__MODULE__{
          program: IR.Program.t(),
          spans: %{IR.id() => IR.Span.t()},
          docs: %{IR.id() => String.t()},
          files: [Path.t()],
          ends: %{IR.id() => pos_integer()},
          comments: %{pos_integer() => {:own | :trailing, String.t()}}
        }
end

defmodule Herbrand.Dl.Parser do
  @moduledoc """
  Reads FlowLog's Datalog dialect into `Herbrand.IR`.

  The grammar is FlowLog's (`flowlog-parser/src/grammar.pest`), read by a
  hand-written recursive-descent parser. It reads the dialect whole where
  that costs nothing (every type, operator, aggregate and literal form)
  and refuses, by name, the constructs the IR has no node for: `.plan`,
  `.printsize`, `.override`, `.extern`, `overridable`, component type
  parameters, multiple inheritance and nested component definitions.

  ## Includes

  `.include "path"` is resolved relative to the including file, and the
  included file's statements take the directive's place. A file reached a
  second time, by any spelling of its path, is skipped; a file that
  includes itself, directly or not, is an error. The result is one
  program, so a name may be used in one file and declared in another.

  With `includes: :keep` one file is read alone: each directive stays in
  place as a `Herbrand.IR.Include` holding the path as spelled, no other
  file is opened, and the file's comments are returned with it. That is
  the form a printer works from, one file to one unit.

  ## Parentheses

  Inside a body, `(` opens either a value (a tuple or grouped arithmetic)
  or a group of conditions, and only what follows the matching `)` says
  which: `(a, b) = t` takes a tuple apart, `(p(a), q(b))` is two atoms.
  As in FlowLog's grammar, the interior is read once, neutrally, and then
  interpreted.

  ## Stability

  Documented, not promised: the dialect read follows FlowLog's grammar.
  While Herbrand is 0.x a minor release may change it; a caller pins
  `~> 0.1.0` (see `Herbrand`, "What is promised").
  """

  alias Herbrand.Dl.Lexer
  alias Herbrand.Dl.Parsed
  alias Herbrand.Dl.ParseError
  alias Herbrand.IR

  @keywords ~w[as fn overridable static append mutable True False count sum min max mean]

  @primitives %{
    "int8" => :int8,
    "int16" => :int16,
    "int32" => :int32,
    "number" => :int32,
    "int64" => :int64,
    "uint8" => :uint8,
    "uint16" => :uint16,
    "uint32" => :uint32,
    "unsigned" => :uint32,
    "uint64" => :uint64,
    "float" => :f32,
    "f32" => :f32,
    "f64" => :f64,
    "string" => :symbol,
    "symbol" => :symbol,
    "bool" => :bool,
    "id128" => :id128
  }

  # Binding strength, weakest first, as FlowLog groups a flat expression.
  @operators %{
    :+ => {:add, 4},
    :- => {:sub, 4},
    :* => {:mul, 5},
    :/ => {:div, 5},
    :% => {:mod, 5},
    :^ => {:pow, 6}
  }

  @word_operators %{
    "bor" => {:bor, 0},
    "bxor" => {:bxor, 1},
    "band" => {:band, 2},
    "bshl" => {:bshl, 3},
    "bshr" => {:bshr, 3},
    "bshru" => {:bshru, 3}
  }

  @compare_ops %{:= => :eq, :!= => :ne, :< => :lt, :<= => :le, :> => :gt, :>= => :ge}

  @string_constraints %{"match" => :match, "contains" => :contains}
  @lattices %{"min" => :min, "max" => :max}
  @aggregates %{"sum" => :sum, "min" => :min, "max" => :max, "mean" => :mean}

  @unsupported %{
    "plan" => "a `.plan` join-order hint",
    "printsize" => "a `.printsize` directive",
    "override" => "an `.override` directive",
    "extern" => "an `.extern` function declaration"
  }

  @typedoc """
  Options of the parsing functions:

    * `:includes` — `:splice` (the default) reads every included file into
      the one program; `:keep` reads this file alone and leaves each
      directive as a `Herbrand.IR.Include`;
    * `:file` — for text, the name it goes by in spans and errors, and the
      file its includes are relative to (default `"nofile"`, which resolves
      includes against the current directory).
  """
  @type option :: {:includes, :splice | :keep} | {:file, Path.t()}

  @doc """
  Parses the program at `path` and every file it includes, or with
  `includes: :keep` that file alone.
  """
  @spec parse_file(Path.t(), [option()]) :: {:ok, Parsed.t()} | {:error, ParseError.t()}
  def parse_file(path, opts \\ []) do
    {:ok, parse_file!(path, opts)}
  rescue
    error in ParseError -> {:error, error}
  end

  @doc """
  Parses the file at `path` (`parse_file/2`), raising
  `Herbrand.Dl.ParseError` when it does not parse or cannot be read.
  """
  @spec parse_file!(Path.t(), [option()]) :: Parsed.t()
  def parse_file!(path, opts \\ []) do
    path = Path.expand(path)

    case File.read(path) do
      {:ok, source} ->
        parse_root(source, path, includes(opts))

      {:error, reason} ->
        raise ParseError,
          file: path,
          line: 1,
          column: 1,
          message: "cannot read the program: #{:file.format_error(reason)}"
    end
  end

  @doc "Parses program text, with the options of `t:option/0`."
  @spec parse_string(String.t(), [option()]) :: {:ok, Parsed.t()} | {:error, ParseError.t()}
  def parse_string(source, opts \\ []) do
    {:ok, parse_string!(source, opts)}
  rescue
    error in ParseError -> {:error, error}
  end

  @doc "Parses program text (`parse_string/2`), raising `Herbrand.Dl.ParseError`."
  @spec parse_string!(String.t(), [option()]) :: Parsed.t()
  def parse_string!(source, opts \\ []) when is_binary(source) do
    parse_root(source, Path.expand(Keyword.get(opts, :file, "nofile")), includes(opts))
  end

  defp includes(opts) do
    case Keyword.get(opts, :includes, :splice) do
      mode when mode in [:splice, :keep] -> mode
      other -> raise ArgumentError, "`:includes` is `:splice` or `:keep`, not #{inspect(other)}"
    end
  end

  defp parse_root(source, path, includes) do
    walk = %{done: MapSet.new(), stack: [path], files: [path], includes: includes, comments: %{}}
    {entries, walk} = parse_source(source, path, walk)
    {spans, docs, ends} = tables(entries, [], {%{}, %{}, %{}})

    %Parsed{
      program: %IR.Program{statements: Enum.map(entries, &elem(&1, 0))},
      spans: spans,
      docs: docs,
      files: Enum.reverse(walk.files),
      ends: ends,
      comments: walk.comments
    }
  end

  # One file's statements, each with what the IR leaves out (`entry/4`),
  # the statements of the files it includes in place of their directives.
  defp parse_source(source, file, walk) do
    {tokens, own, trailing} = Lexer.scan(source)

    walk =
      if walk.includes == :keep,
        do: %{walk | comments: comments(own, trailing)},
        else: walk

    statements(tokens, %{file: file, source: source, comments: own}, walk, [])
  rescue
    error in ParseError ->
      reraise %{error | file: error.file || file}, __STACKTRACE__
  end

  # A line holds one comment: it runs to the line's end.
  defp comments(own, trailing) do
    own = Map.new(own, fn {line, text} -> {line, {:own, text}} end)
    Enum.reduce(trailing, own, fn {line, text}, acc -> Map.put(acc, line, {:trailing, text}) end)
  end

  # ---------------------------------------------------------------------------
  # Statements
  # ---------------------------------------------------------------------------

  defp statements([{:eof, nil, _pos}], _ctx, walk, acc), do: {Enum.reverse(acc), walk}

  defp statements(ts, ctx, walk, acc) do
    case statement(ts, ctx, :program) do
      {:include, path, pos, rest} when walk.includes == :keep ->
        entry = ended(entry(%IR.Include{unit: path}, ctx, pos), ts, rest)
        statements(rest, ctx, walk, [entry | acc])

      {:include, path, pos, ts} ->
        {entries, walk} = include(path, pos, ctx, walk)
        statements(ts, ctx, walk, Enum.reverse(entries, acc))

      {entry, rest} ->
        statements(rest, ctx, walk, [ended(entry, ts, rest) | acc])
    end
  end

  # The entry with the line of its statement's last token: the token of
  # `ts` just before `rest` begins.
  defp ended({statement, meta}, ts, [{_, _, {_, _, stop, _}} | _]),
    do: {statement, Map.put(meta, :stop, last_line(ts, stop))}

  defp last_line([{_, _, {line, _, _, _}}, {_, _, {_, _, start, _}} | _], stop)
       when start >= stop,
       do: line

  defp last_line([_ | ts], stop), do: last_line(ts, stop)

  defp include(spelled, pos, ctx, walk) do
    path = Path.expand(spelled, Path.dirname(ctx.file))

    cond do
      path in walk.stack ->
        chain = Enum.map_join(Enum.reverse([path | walk.stack]), " includes ", &Path.basename/1)
        fail(ctx, pos, "this include is circular: #{chain}")

      MapSet.member?(walk.done, path) ->
        {[], walk}

      true ->
        case File.read(path) do
          {:ok, source} ->
            inner = %{walk | stack: [path | walk.stack], files: [path | walk.files]}
            {entries, inner} = parse_source(source, path, inner)
            {entries, %{inner | stack: walk.stack, done: MapSet.put(inner.done, path)}}

          {:error, reason} ->
            fail(ctx, pos, "cannot read the included file #{path}: #{:file.format_error(reason)}")
        end
    end
  end

  defp members([{:"}", nil, _pos} | ts], _ctx, acc), do: {Enum.reverse(acc), ts}

  defp members([{:eof, nil, pos}], ctx, _acc),
    do: fail(ctx, pos, "the component's `{` is never closed")

  defp members(ts, ctx, acc) do
    {entry, rest} = statement(ts, ctx, :component)
    members(rest, ctx, [ended(entry, ts, rest) | acc])
  end

  # A `.` with a word right after it opens a directive.
  defp statement([{:., nil, dot}, {:ident, name, word} | ts], ctx, where)
       when elem(dot, 3) == elem(word, 2),
       do: directive(name, ts, ctx, where, dot)

  defp statement([{:ident, _name, _pos} | _] = ts, ctx, _where), do: rule_or_fact(ts, ctx)

  defp statement([{_kind, _value, pos} | _], ctx, _where),
    do: fail(ctx, pos, "expected a declaration, a directive, a rule or a fact")

  defp directive("decl", ts, ctx, _where, pos) do
    {name, _pos, ts} = identifier(ts, ctx, "a relation name")
    ts = expect(ts, :"(", ctx, "`(` after the relation's name")
    {fields, ts} = fields(ts, ctx)
    {mode, ts} = mode(ts)

    case ts do
      [{:ident, "overridable", at} | _] ->
        unsupported(ctx, at, "an `overridable` relation")

      _ ->
        {entry(%IR.Relation{name: name, fields: fields, mode: mode}, ctx, pos), ts}
    end
  end

  defp directive("type", ts, ctx, _where, pos) do
    {name, _pos, ts} = identifier(ts, ctx, "a type name")

    {kind, ts} =
      case ts do
        [{:=, nil, _} | ts] -> {:alias, ts}
        [{:"<:", nil, _} | ts] -> {:subtype, ts}
        [{_, _, at} | _] -> fail(ctx, at, "expected `=` or `<:` after the type's name")
      end

    {type, ts} = type_ref(ts, ctx)
    {entry(%IR.TypeDecl{name: name, kind: kind, type: type}, ctx, pos), ts}
  end

  defp directive("input", ts, ctx, _where, pos) do
    {relation, _pos, ts} = dotted(ts, ctx, "a relation")
    {params, ts} = io_params(ts, ctx)
    {entry(%IR.Input{relation: relation, params: params}, ctx, pos), ts}
  end

  defp directive("output", ts, ctx, _where, pos) do
    {relation, _pos, ts} = dotted(ts, ctx, "a relation")
    {params, ts} = io_params(ts, ctx)
    {entry(%IR.Output{relation: relation, params: params}, ctx, pos), ts}
  end

  defp directive("limitsize", ts, ctx, _where, pos) do
    {relation, _pos, ts} = dotted(ts, ctx, "a relation")
    ts = expect(ts, :"(", ctx, "`(n=ROWS)` after the relation")

    case ts do
      [{:ident, "n", _}, {:=, nil, _}, {:int, rows, _}, {:")", nil, _} | ts] ->
        {entry(%IR.Limit{relation: relation, rows: rows}, ctx, pos), ts}

      [{:ident, "n", _}, {:=, nil, _}, {:+, nil, sign}, {:int, rows, digits}, {:")", nil, _} | ts]
      when elem(sign, 3) == elem(digits, 2) ->
        {entry(%IR.Limit{relation: relation, rows: rows}, ctx, pos), ts}

      [{_, _, at} | _] ->
        fail(
          ctx,
          at,
          "a size limit is written `(n=ROWS)`, with a number of rows that is not negative"
        )
    end
  end

  defp directive("include", [{:string, path, _} | ts], _ctx, :program, pos),
    do: {:include, path, pos, ts}

  defp directive("include", [{_, _, at} | _], ctx, :program, _pos),
    do: fail(ctx, at, "expected the included file's path, in quotes")

  defp directive("include", _ts, ctx, :component, pos),
    do: fail(ctx, pos, "a file cannot be included inside a component")

  defp directive("comp", _ts, ctx, :component, pos),
    do: unsupported(ctx, pos, "a component defined inside a component")

  defp directive("comp", ts, ctx, :program, pos) do
    {name, _pos, ts} = identifier(ts, ctx, "a component name")
    ts = no_type_arguments(ts, ctx)

    {parent, ts} =
      case ts do
        [{:":", nil, _} | ts] ->
          {parent, _pos, ts} = identifier(ts, ctx, "the inherited component's name")
          ts = no_type_arguments(ts, ctx)

          case ts do
            [{:",", nil, at} | _] -> unsupported(ctx, at, "a component that inherits several")
            _ -> {parent, ts}
          end

        _ ->
          {nil, ts}
      end

    ts = expect(ts, :"{", ctx, "`{` to open the component's body")
    {entries, ts} = members(ts, ctx, [])
    component = %IR.Component{name: name, parent: parent, body: Enum.map(entries, &elem(&1, 0))}
    {entry(component, ctx, pos, entries), ts}
  end

  defp directive("init", ts, ctx, _where, pos) do
    {name, _pos, ts} = identifier(ts, ctx, "an instance name")
    ts = expect(ts, :=, ctx, "`=` after the instance's name")
    {component, _pos, ts} = identifier(ts, ctx, "a component name")
    ts = no_type_arguments(ts, ctx)
    {entry(%IR.Init{name: name, component: component}, ctx, pos), ts}
  end

  defp directive(name, _ts, ctx, _where, pos) when is_map_key(@unsupported, name),
    do: unsupported(ctx, pos, Map.fetch!(@unsupported, name))

  defp directive(name, _ts, ctx, _where, pos),
    do: fail(ctx, pos, "unknown directive `.#{name}`")

  # The text's type arguments of a component (`.comp Walk<T>`) are not
  # read: refused wherever a component's name is written, in its
  # declaration, its parent and an instance, with the one message.
  defp no_type_arguments([{:<, nil, at} | _], ctx),
    do: unsupported(ctx, at, "a component with type parameters")

  defp no_type_arguments(ts, _ctx), do: ts

  defp mode([{:ident, "mutable", _} | ts]), do: {:mutable, ts}
  defp mode([{:ident, "static", _} | ts]), do: {:static, ts}
  defp mode([{:ident, "append", _} | ts]), do: {:append, ts}
  defp mode(ts), do: {nil, ts}

  defp fields([{:")", nil, _} | ts], _ctx), do: {[], ts}
  defp fields(ts, ctx), do: fields(ts, ctx, [])

  defp fields(ts, ctx, acc) do
    {name, ts} = attribute_name(ts, ctx)
    ts = expect(ts, :":", ctx, "`:` and a type after the column's name")
    {type, ts} = column_type(ts, ctx)
    acc = [%IR.Field{name: name, type: type} | acc]

    case ts do
      [{:",", nil, _} | ts] -> fields(ts, ctx, acc)
      [{:")", nil, _} | ts] -> {Enum.reverse(acc), ts}
      [{_, _, at} | _] -> fail(ctx, at, "expected `,` or `)` after a column")
    end
  end

  # A column is named as a variable is, so Doop's `?name` is allowed.
  defp attribute_name([{:ident, name, pos} | ts], ctx) do
    if name in @keywords, do: fail(ctx, pos, "`#{name}` is a keyword, not a name")
    {name, ts}
  end

  defp attribute_name([{_, _, at} | _], ctx), do: fail(ctx, at, "expected a column name")

  defp column_type([{:ident, lattice, _}, {:<, nil, _} | ts], ctx)
       when is_map_key(@lattices, lattice) do
    {type, ts} = type_ref(ts, ctx)
    ts = expect(ts, :>, ctx, "`>` to close the lattice's type")
    {{Map.fetch!(@lattices, lattice), type}, ts}
  end

  defp column_type(ts, ctx), do: type_ref(ts, ctx)

  defp type_ref([{:"(", nil, _} | ts], ctx), do: tuple_fields(ts, ctx, [])

  defp type_ref([{:ident, _, _} | _] = ts, ctx) do
    {name, _pos, ts} = dotted(ts, ctx, "a type")

    case Map.fetch(@primitives, name) do
      {:ok, primitive} -> {primitive, ts}
      :error -> {{:named, name}, ts}
    end
  end

  defp type_ref([{_, _, at} | _], ctx), do: fail(ctx, at, "expected a type")

  defp tuple_fields(ts, ctx, acc) do
    {name, ts} = attribute_name(ts, ctx)
    ts = expect(ts, :":", ctx, "`:` and a type after the field's name")
    {type, ts} = type_ref(ts, ctx)
    acc = [{name, type} | acc]

    case ts do
      [{:",", nil, _} | ts] -> tuple_fields(ts, ctx, acc)
      [{:")", nil, _} | ts] -> {{:tuple, Enum.reverse(acc)}, ts}
      [{_, _, at} | _] -> fail(ctx, at, "expected `,` or `)` after a tuple type's field")
    end
  end

  defp io_params([{:"(", nil, _}, {:")", nil, _} | ts], _ctx), do: {[], ts}
  defp io_params([{:"(", nil, _} | ts], ctx), do: io_params(ts, ctx, [])
  defp io_params(ts, _ctx), do: {[], ts}

  defp io_params(ts, ctx, acc) do
    {name, _pos, ts} = identifier(ts, ctx, "a parameter name")
    ts = expect(ts, :=, ctx, "`=` after the parameter's name")

    {value, ts} =
      case ts do
        [{:string, value, _} | ts] -> {value, ts}
        [{_, _, at} | _] -> fail(ctx, at, "a parameter's value is a string")
      end

    acc = [{name, value} | acc]

    case ts do
      [{:",", nil, _} | ts] -> io_params(ts, ctx, acc)
      [{:")", nil, _} | ts] -> {Enum.reverse(acc), ts}
      [{_, _, at} | _] -> fail(ctx, at, "expected `,` or `)` after a parameter")
    end
  end

  # ---------------------------------------------------------------------------
  # Rules and facts
  # ---------------------------------------------------------------------------

  defp rule_or_fact([{:ident, _, pos} | _] = ts, ctx) do
    {heads, ts} = heads(ts, ctx, [])

    case {heads, ts} do
      {[{%IR.Atom{relation: relation, args: args}, _span}], [{:., nil, _} | ts]} ->
        {entry(%IR.Fact{relation: relation, args: args}, ctx, pos), ts}

      {_heads, [{:., nil, at} | _]} ->
        fail(ctx, at, "a fact has one head; expected `:-` and a body after several")

      {heads, [{:":-", nil, _} | ts]} ->
        {alternatives, _trailing, ts} = bodies(ts, ctx, false)
        ts = expect(ts, :., ctx, "`,`, `;` or the `.` that ends the rule")
        {body, spans} = group(alternatives, ctx)
        rule = %IR.Rule{heads: Enum.map(heads, &elem(&1, 0)), body: body}
        {entry(rule, ctx, pos, %{heads: Enum.map(heads, &elem(&1, 1)), body: spans}), ts}

      {_heads, [{_, _, at} | _]} ->
        fail(ctx, at, "expected `.` to end a fact, or `:-` and a rule's body")
    end
  end

  defp heads(ts, ctx, acc) do
    {relation, pos, ts} = dotted(ts, ctx, "a relation")
    ts = expect(ts, :"(", ctx, "`(` after the relation's name")
    {args, ts} = head_args(ts, ctx)
    acc = [{%IR.Atom{relation: relation, args: args}, span(ctx, pos)} | acc]

    case ts do
      [{:",", nil, _} | ts] -> heads(ts, ctx, acc)
      _ -> {Enum.reverse(acc), ts}
    end
  end

  defp head_args([{:")", nil, _} | ts], _ctx), do: {[], ts}
  defp head_args(ts, ctx), do: head_args(ts, ctx, [])

  defp head_args(ts, ctx, acc) do
    {raw, ts} = expr(ts, ctx)
    acc = [value(raw, ctx) | acc]

    case ts do
      [{:",", nil, _} | ts] -> head_args(ts, ctx, acc)
      [{:")", nil, _} | ts] -> {Enum.reverse(acc), ts}
      [{_, _, at} | _] -> fail(ctx, at, "expected `,` or `)` after an argument")
    end
  end

  # ---------------------------------------------------------------------------
  # Bodies, read neutrally
  #
  # A raw item is `{:negated, call, pos}`, `{:compare, op, left, right}`,
  # `{:expr, raw}` or `{:wildcard, pos}`. A raw expression is `{:var, name,
  # pos}`, `{:const, constant, pos}`, `{:binop, op, left, right}`, `{:call,
  # name, args, pos}` (an argument may be `{:wildcard, pos}`), `{:cast, raw,
  # type, pos}`, `{:aggregate, op, target, body, pos}` or `{:paren,
  # alternatives, trailing_comma?, pos}`.
  # ---------------------------------------------------------------------------

  # Alternatives separated by `;`, each of items separated by `,`. Inside
  # parentheses an item may be `_` and a comma may trail.
  defp bodies(ts, ctx, paren?) do
    {items, trailing, ts} = items(ts, ctx, paren?, [])

    case ts do
      [{:";", nil, at} | _] when trailing ->
        fail(ctx, at, "a comma cannot come before `;`")

      [{:";", nil, _} | ts] ->
        {alternatives, trailing, ts} = bodies(ts, ctx, paren?)
        {[items | alternatives], trailing, ts}

      _ ->
        {[items], trailing, ts}
    end
  end

  defp items(ts, ctx, paren?, acc) do
    {item, ts} = item(ts, ctx, paren?)
    acc = [item | acc]

    case ts do
      [{:",", nil, _}, {:")", nil, _} | _] when paren? -> {Enum.reverse(acc), true, tl(ts)}
      [{:",", nil, _} | ts] -> items(ts, ctx, paren?, acc)
      _ -> {Enum.reverse(acc), false, ts}
    end
  end

  defp item([{:!, nil, pos}, {:"(", nil, _} | ts], ctx, _paren?) do
    {call, ts} = negated_call(ts, ctx)
    {{:negated, call, pos}, expect(ts, :")", ctx, "`)` to close the negated atom")}
  end

  defp item([{:!, nil, pos} | ts], ctx, _paren?) do
    {call, ts} = negated_call(ts, ctx)
    {{:negated, call, pos}, ts}
  end

  defp item([{:underscore, nil, pos} | ts], _ctx, true), do: {{:wildcard, pos}, ts}

  defp item(ts, ctx, _paren?) do
    {left, ts} = expr(ts, ctx)

    case ts do
      [{kind, nil, _} | ts] when is_map_key(@compare_ops, kind) ->
        {right, ts} = expr(ts, ctx)
        {{:compare, Map.fetch!(@compare_ops, kind), left, right}, ts}

      _ ->
        {{:expr, left}, ts}
    end
  end

  defp negated_call(ts, ctx) do
    case call(ts, ctx) do
      {call, ts} -> {call, ts}
      :none -> fail(ctx, elem(hd(ts), 2), "`!` negates one atom or one string constraint")
    end
  end

  # A name applied to arguments, when one starts here: an atom, a string
  # constraint or a function call, as its place decides.
  defp call(ts, ctx) do
    case call_name(ts) do
      {name, pos, [{:"(", nil, _} | ts]} ->
        for segment <- String.split(name, "."),
            segment in @keywords or String.starts_with?(segment, "?"),
            do: fail(ctx, pos, "`#{segment}` is not a name a relation or a function can have")

        {args, ts} = call_args(ts, ctx)
        {{:call, name, args, pos}, ts}

      _ ->
        :none
    end
  end

  # ---------------------------------------------------------------------------
  # Expressions, read neutrally
  # ---------------------------------------------------------------------------

  defp expr(ts, ctx), do: expr(ts, ctx, 0)

  defp expr(ts, ctx, weakest) do
    {left, ts} = factor(ts, ctx)
    climb(left, ts, ctx, weakest)
  end

  # Operators of one strength group from the left, except `^`.
  defp climb(left, ts, ctx, weakest) do
    case operator(ts) do
      {op, strength, ts} when strength >= weakest ->
        {right, ts} = expr(ts, ctx, if(op == :pow, do: strength, else: strength + 1))
        climb({:binop, op, left, right}, ts, ctx, weakest)

      _ ->
        {left, ts}
    end
  end

  defp operator([{kind, nil, _} | ts]) when is_map_key(@operators, kind) do
    {op, strength} = Map.fetch!(@operators, kind)
    {op, strength, ts}
  end

  defp operator([{:ident, word, _} | ts]) when is_map_key(@word_operators, word) do
    {op, strength} = Map.fetch!(@word_operators, word)
    {op, strength, ts}
  end

  defp operator(_ts), do: :none

  defp factor([{:ident, "as", pos}, {:"(", nil, _} | ts], ctx) do
    {raw, ts} = factor(ts, ctx)
    ts = expect(ts, :",", ctx, "`,` and the type to cast to")
    {type, ts} = type_ref(ts, ctx)
    {{:cast, raw, type, pos}, expect(ts, :")", ctx, "`)` to close the cast")}
  end

  defp factor([{:ident, "True", pos} | ts], _ctx), do: {{:const, %IR.Bool{value: true}, pos}, ts}

  defp factor([{:ident, "False", pos} | ts], _ctx),
    do: {{:const, %IR.Bool{value: false}, pos}, ts}

  # A sign belongs to a number only when nothing separates them.
  defp factor([{sign, nil, pos}, {kind, value, digits} | ts], _ctx)
       when sign in [:+, :-] and kind in [:int, :float] and elem(pos, 3) == elem(digits, 2),
       do: {{:const, number(kind, sign, value), pos}, ts}

  defp factor([{:int, value, pos} | ts], _ctx), do: {{:const, %IR.Int{value: value}, pos}, ts}
  defp factor([{:float, text, pos} | ts], _ctx), do: {{:const, %IR.Float{text: text}, pos}, ts}
  defp factor([{:string, value, pos} | ts], _ctx), do: {{:const, %IR.Str{value: value}, pos}, ts}

  defp factor([{:ident, "count", pos}, {:":", nil, _} | ts], ctx) do
    {body, ts} = aggregate_body(ts, ctx)
    {{:aggregate, :count, nil, body, pos}, ts}
  end

  # `min(a, b)` and `max(a, b, c)` are the least and the greatest of two
  # values or more. The parenthesis and the comma tell the call from an
  # aggregate of the same word, whose target is one value before a `:`.
  defp factor([{:ident, op, pos}, {:"(", nil, _} = open | ts], ctx) when op in ["min", "max"] do
    if extremum?(ts, 1, false) do
      {args, ts} = call_args(ts, ctx)
      {{:call, op, args, pos}, ts}
    else
      aggregate(op, pos, [open | ts], ctx)
    end
  end

  defp factor([{:ident, op, pos} | ts], ctx) when is_map_key(@aggregates, op),
    do: aggregate(op, pos, ts, ctx)

  defp factor([{:"(", nil, pos} | ts], ctx) do
    {alternatives, trailing, ts} = bodies(ts, ctx, true)
    {{:paren, alternatives, trailing, pos}, expect(ts, :")", ctx, "`,`, `;` or `)`")}
  end

  defp factor([{:ident, name, pos} | rest] = ts, ctx) do
    case call(ts, ctx) do
      {call, ts} ->
        {call, ts}

      :none ->
        if name in @keywords, do: fail(ctx, pos, "`#{name}` is a keyword, not a variable")
        {{:var, name, pos}, rest}
    end
  end

  defp factor([{:underscore, nil, pos} | _], ctx),
    do: fail(ctx, pos, "`_` stands for an atom's argument or a tuple's component, not a value")

  defp factor([{_, _, pos} | _], ctx), do: fail(ctx, pos, "expected a value")

  # Whether the parenthesis just opened closes on a call of `min` or
  # `max`: it holds a comma of its own, and no `:` follows it.
  defp extremum?([{open, nil, _} | ts], depth, comma?) when open in [:"(", :"{"],
    do: extremum?(ts, depth + 1, comma?)

  defp extremum?([{:")", nil, _} | ts], 1, comma?),
    do: comma? and not match?([{:":", nil, _} | _], ts)

  defp extremum?([{close, nil, _} | ts], depth, comma?) when close in [:")", :"}"],
    do: extremum?(ts, depth - 1, comma?)

  defp extremum?([{:",", nil, _} | ts], 1, _comma?), do: extremum?(ts, 1, true)
  defp extremum?([_token | ts], depth, comma?), do: extremum?(ts, depth, comma?)
  defp extremum?([], _depth, _comma?), do: false

  defp aggregate(op, pos, ts, ctx) do
    {target, ts} = expr(ts, ctx)
    ts = expect(ts, :":", ctx, "`:` and the body the aggregate ranges over")
    {body, ts} = aggregate_body(ts, ctx)
    {{:aggregate, Map.fetch!(@aggregates, op), target, body, pos}, ts}
  end

  defp number(:int, :+, value), do: %IR.Int{value: value}
  defp number(:int, :-, value), do: %IR.Int{value: -value}
  defp number(:float, :+, text), do: %IR.Float{text: text}
  defp number(:float, :-, text), do: %IR.Float{text: "-" <> text}

  # A possibly dotted name, when one starts here: `{name, pos, rest}`.
  defp call_name([{:ident, name, pos} | ts]), do: call_name(ts, [name], pos, pos)
  defp call_name(_ts), do: :none

  defp call_name([{:., nil, dot}, {:ident, name, word} | ts], names, pos, last)
       when elem(last, 3) == elem(dot, 2) and elem(dot, 3) == elem(word, 2),
       do: call_name(ts, [name | names], pos, word)

  defp call_name(ts, names, pos, _last), do: {names |> Enum.reverse() |> Enum.join("."), pos, ts}

  defp call_args([{:")", nil, _} | ts], _ctx), do: {[], ts}
  defp call_args(ts, ctx), do: call_args(ts, ctx, [])

  defp call_args(ts, ctx, acc) do
    {arg, ts} =
      case ts do
        [{:underscore, nil, pos} | ts] -> {{:wildcard, pos}, ts}
        _ -> expr(ts, ctx)
      end

    acc = [arg | acc]

    case ts do
      [{:",", nil, _} | ts] -> call_args(ts, ctx, acc)
      [{:")", nil, _} | ts] -> {Enum.reverse(acc), ts}
      [{_, _, at} | _] -> fail(ctx, at, "expected `,` or `)` after an argument")
    end
  end

  # An aggregate ranges over one atom, or over the atoms, comparisons and
  # string constraints between braces.
  defp aggregate_body([{:"{", nil, _} | ts], ctx) do
    {items, _trailing, ts} = items(ts, ctx, false, [])
    ts = expect(ts, :"}", ctx, "`,` or `}` in the aggregate's body")
    {Enum.map(items, &aggregate_literal(&1, ctx)), ts}
  end

  defp aggregate_body(ts, ctx) do
    case call(ts, ctx) do
      {{:call, name, args, _pos}, ts} ->
        {[atom(name, args, ctx)], ts}

      :none ->
        fail(ctx, elem(hd(ts), 2), "an aggregate ranges over an atom, or a body in braces")
    end
  end

  defp aggregate_literal({:negated, {:call, name, [_, _] = args, pos}, _}, ctx)
       when is_map_key(@string_constraints, name) do
    %IR.Not{literal: condition({:call, name, args, pos}, ctx)}
  end

  defp aggregate_literal({:negated, _call, pos}, ctx),
    do: fail(ctx, pos, "an aggregate's body cannot negate an atom")

  defp aggregate_literal({:compare, op, left, right}, ctx),
    do: %IR.Compare{op: op, left: value(left, ctx), right: value(right, ctx)}

  defp aggregate_literal({:expr, {:call, _, _, _} = call}, ctx), do: condition(call, ctx)

  defp aggregate_literal({:expr, raw}, ctx),
    do: fail(ctx, raw_pos(raw), "expected an atom or a comparison in the aggregate's body")

  # ---------------------------------------------------------------------------
  # Interpreting what was read: as conditions
  # ---------------------------------------------------------------------------

  # The literals of a group, and their spans as `{span, alternatives}`
  # trees. One alternative is a conjunction, spliced into whatever holds
  # the group; several are one disjunction.
  defp group([items], ctx), do: conjunction(items, ctx)

  defp group([first | _] = alternatives, ctx) do
    {literals, spans} = alternatives |> Enum.map(&conjunction(&1, ctx)) |> Enum.unzip()
    {[%IR.Or{alternatives: literals}], [{span(ctx, item_pos(hd(first))), spans}]}
  end

  defp conjunction(items, ctx) do
    {literals, spans} = items |> Enum.map(&literals(&1, ctx)) |> Enum.unzip()
    {Enum.concat(literals), Enum.concat(spans)}
  end

  defp literals({:negated, call, pos}, ctx),
    do: {[%IR.Not{literal: condition(call, ctx)}], [{span(ctx, pos), []}]}

  defp literals({:compare, op, left, right}, ctx) do
    compare = %IR.Compare{op: op, left: value(left, ctx), right: value(right, ctx)}
    {[compare], [{span(ctx, raw_pos(left)), []}]}
  end

  defp literals({:expr, {:call, _name, _args, pos} = call}, ctx),
    do: {[condition(call, ctx)], [{span(ctx, pos), []}]}

  defp literals({:expr, {:paren, _alternatives, true, pos}}, ctx),
    do: fail(ctx, pos, "a group of conditions cannot end in a comma")

  defp literals({:expr, {:paren, alternatives, false, _pos}}, ctx), do: group(alternatives, ctx)

  defp literals({:expr, raw}, ctx),
    do: fail(ctx, raw_pos(raw), "expected a condition: an atom, a comparison or a group")

  defp literals({:wildcard, pos}, ctx), do: fail(ctx, pos, "`_` is not a condition")

  # A bare call in a condition's place is a string constraint when it is
  # spelled as one, and an atom otherwise.
  defp condition({:call, op, [left, right], _pos}, ctx)
       when is_map_key(@string_constraints, op) do
    %IR.StringConstraint{
      op: Map.fetch!(@string_constraints, op),
      left: value(left, ctx),
      right: value(right, ctx)
    }
  end

  defp condition({:call, name, args, _pos}, ctx), do: atom(name, args, ctx)

  defp atom(name, args, ctx),
    do: %IR.Atom{relation: name, args: Enum.map(args, &atom_arg(&1, ctx))}

  defp atom_arg({:var, name, _pos}, _ctx), do: %IR.Var{name: name}
  defp atom_arg({:const, constant, _pos}, _ctx), do: constant
  defp atom_arg({:wildcard, _pos}, _ctx), do: %IR.Wildcard{}

  defp atom_arg(raw, ctx) do
    fail(
      ctx,
      raw_pos(raw),
      "an atom's arguments are variables, constants and `_`; bind an expression first (`v = ...`)"
    )
  end

  # ---------------------------------------------------------------------------
  # Interpreting what was read: as values
  # ---------------------------------------------------------------------------

  defp value({:var, name, _pos}, _ctx), do: %IR.Var{name: name}
  defp value({:const, constant, _pos}, _ctx), do: constant

  defp value({:binop, op, left, right}, ctx),
    do: %IR.BinOp{op: op, left: value(left, ctx), right: value(right, ctx)}

  defp value({:call, name, args, pos}, ctx) do
    if String.contains?(name, "."), do: fail(ctx, pos, "a function's name has no dots")
    # FlowLog's `ftoi` is the surface's `trunc`, which the IR holds.
    name = if name == "ftoi", do: "trunc", else: name
    %IR.Call{name: name, args: Enum.map(args, &value(&1, ctx))}
  end

  defp value({:cast, raw, type, _pos}, ctx), do: %IR.Cast{expr: value(raw, ctx), type: type}

  defp value({:aggregate, op, target, body, _pos}, ctx),
    do: %IR.Aggregate{op: op, target: target && value(target, ctx), body: body}

  defp value({:wildcard, pos}, ctx),
    do: fail(ctx, pos, "`_` stands for an atom's argument or a tuple's component, not a value")

  defp value({:paren, [_, _ | _], _trailing, pos}, ctx),
    do: fail(ctx, pos, "a value cannot hold `;`")

  # `(a)` groups; `(a,)` and `(a, b)` are tuples, whose components may be `_`.
  defp value({:paren, [[{:expr, raw}]], false, _pos}, ctx), do: value(raw, ctx)

  defp value({:paren, [[{:wildcard, pos}]], false, _pos}, ctx),
    do: fail(ctx, pos, "`(_)` is not a value; a one-component tuple is written `(_,)`")

  defp value({:paren, [items], _trailing, _pos}, ctx),
    do: %IR.Tuple{elements: Enum.map(items, &element(&1, ctx))}

  defp element({:expr, raw}, ctx), do: value(raw, ctx)
  defp element({:wildcard, _pos}, _ctx), do: %IR.Wildcard{}

  defp element({:compare, _op, left, _right}, ctx),
    do: fail(ctx, raw_pos(left), "a comparison is not a value")

  defp element({:negated, _call, pos}, ctx), do: fail(ctx, pos, "a negation is not a value")

  defp item_pos({:negated, _call, pos}), do: pos
  defp item_pos({:compare, _op, left, _right}), do: raw_pos(left)
  defp item_pos({:expr, raw}), do: raw_pos(raw)
  defp item_pos({:wildcard, pos}), do: pos

  defp raw_pos({:binop, _op, left, _right}), do: raw_pos(left)
  defp raw_pos({:var, _, pos}), do: pos
  defp raw_pos({:const, _, pos}), do: pos
  defp raw_pos({:call, _, _, pos}), do: pos
  defp raw_pos({:cast, _, _, pos}), do: pos
  defp raw_pos({:aggregate, _, _, _, pos}), do: pos
  defp raw_pos({:paren, _, _, pos}), do: pos
  defp raw_pos({:wildcard, pos}), do: pos

  # ---------------------------------------------------------------------------
  # Names, spans and the side tables
  # ---------------------------------------------------------------------------

  defp identifier([{:ident, name, pos} | ts], ctx, what) do
    cond do
      name in @keywords -> fail(ctx, pos, "`#{name}` is a keyword; expected #{what}")
      String.starts_with?(name, "?") -> fail(ctx, pos, "expected #{what}, not a `?` variable")
      true -> {name, pos, ts}
    end
  end

  defp identifier([{_, _, pos} | _], ctx, what), do: fail(ctx, pos, "expected #{what}")

  # A name that may be dotted: a relation or type reference.
  defp dotted(ts, ctx, what) do
    case call_name(ts) do
      {name, pos, ts} ->
        for segment <- String.split(name, "."),
            segment in @keywords or String.starts_with?(segment, "?"),
            do: fail(ctx, pos, "expected #{what}, but `#{segment}` is not a name")

        {name, pos, ts}

      :none ->
        fail(ctx, elem(hd(ts), 2), "expected #{what}")
    end
  end

  defp expect([{kind, nil, _} | ts], kind, _ctx, _what), do: ts
  defp expect([{_, _, pos} | _], _kind, ctx, what), do: fail(ctx, pos, "expected #{what}")

  # A statement with what the IR leaves out: where it starts, the comment
  # lines directly above it, and the same for the nodes inside it.
  defp entry(statement, ctx, pos, children \\ nil),
    do: {statement, %{span: span(ctx, pos), doc: doc(ctx, elem(pos, 0)), children: children}}

  defp span(ctx, {line, _, _, _} = pos),
    do: %IR.Span{file: ctx.file, line: line, column: Lexer.column(ctx.source, pos)}

  defp doc(ctx, line) do
    case doc_lines(ctx.comments, line - 1, []) do
      [] -> nil
      lines -> Enum.join(lines, "\n")
    end
  end

  defp doc_lines(comments, line, acc) do
    case comments do
      %{^line => text} -> doc_lines(comments, line - 1, [text | acc])
      _ -> acc
    end
  end

  defp tables(entries, prefix, tables) do
    entries
    |> Enum.with_index()
    |> Enum.reduce(tables, fn {{_statement, meta}, index}, {spans, docs, ends} ->
      id = prefix ++ [index]
      docs = if meta.doc, do: Map.put(docs, id, meta.doc), else: docs
      ends = Map.put(ends, id, meta.stop)
      child_tables(meta.children, id, {Map.put(spans, id, meta.span), docs, ends})
    end)
  end

  defp child_tables(nil, _id, tables), do: tables

  defp child_tables(%{heads: heads, body: body}, id, {spans, docs, ends}) do
    spans =
      heads
      |> Enum.with_index()
      |> Enum.reduce(spans, fn {span, index}, spans ->
        Map.put(spans, id ++ [{:head, index}], span)
      end)

    {literal_spans(body, id, spans), docs, ends}
  end

  defp child_tables(members, id, tables) when is_list(members), do: tables(members, id, tables)

  defp literal_spans(trees, id, spans) do
    trees
    |> Enum.with_index()
    |> Enum.reduce(spans, fn {{span, alternatives}, index}, spans ->
      literal = id ++ [{:body, index}]

      alternatives
      |> Enum.with_index()
      |> Enum.reduce(Map.put(spans, literal, span), fn {trees, alt}, spans ->
        literal_spans(trees, literal ++ [{:alt, alt}], spans)
      end)
    end)
  end

  @spec unsupported(map(), Lexer.pos(), String.t()) :: no_return()
  defp unsupported(ctx, pos, what) do
    fail(ctx, pos, "#{what} is part of FlowLog's grammar that Herbrand does not read")
  end

  @spec fail(map(), Lexer.pos(), String.t()) :: no_return()
  defp fail(ctx, {line, _, _, _} = pos, message) do
    raise ParseError,
      file: ctx.file,
      line: line,
      column: Lexer.column(ctx.source, pos),
      message: message
  end
end
