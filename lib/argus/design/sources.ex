defmodule Argus.Design.Sources do
  @moduledoc """
  What a project's sources name, read from their syntax: what a beam
  cannot say. A call in a module attribute, a macro's body or a `quote`
  runs at compile time and leaves nothing in the beam; a test is
  compiled into none; configuration names functions as `{M, :f, args}`;
  a release script calls `M.f` from shell text.

  Each Elixir file is parsed (never compiled or run) and walked with the
  aliases and imports in scope at each point, so `Accounts.get(id)` under
  `alias MyApp.Accounts` names `MyApp.Accounts.get`. Every other text
  file under `rel/` and every `.eex` template is read for `Mod.fun`
  spellings, resolved against the program's module names by suffix.

  Each Erlang file (`.erl`, `.hrl`, `.app.src`, `.config`, `.escript`,
  a cuttlefish `.schema`) is read as tokens, never preprocessed, so a
  macro or a missing include leaves the rest readable: `m:f(...)`,
  `fun m:f/a`, `?MODULE:f(...)` and an `m, f` side by side (`{m, f,
  ...}`, `apply(m, f, ...)`) name `f` of the program's module `m`, and a
  module's own atoms name its functions (a gen_statem's states). A call
  inside `-ifdef(TEST)` (or `EUNIT`) is a test's. What edoc keeps out of the docs (`@private`,
  `@hidden`), or `-doc false` does, is hidden as a `@doc false` is: a
  tag before `-module` hides the module's every function.
  """

  # The callbacks `:logger` calls on a handler module.
  @logger_handler [:log, :adding_handler, :changing_config, :removing_handler, :filter_config]

  @typedoc "What the sources name, of the program's modules."
  @type t :: %{
          refs: MapSet.t({module(), atom(), String.t()}),
          entries: MapSet.t({module(), atom(), arity()}),
          dynamic: MapSet.t({atom(), arity() | nil, String.t()}),
          tagged: MapSet.t({module(), atom()}),
          rendered: MapSet.t(atom()),
          self_applied: MapSet.t(module() | {module(), String.t()}),
          template_calls: MapSet.t({module(), atom()}),
          doc_refs:
            MapSet.t({module() | Path.t(), module(), atom(), arity() | nil, [module()] | nil}),
          doctests: MapSet.t({module(), [{atom(), arity()}] | :all, [{atom(), arity()}]}),
          hidden: MapSet.t({module(), atom(), arity()} | module()),
          overridable: MapSet.t({module(), atom(), arity()}),
          unreadable: [Path.t()]
        }

  @doc """
  Reads the project's sources and tests; only the modules of `program`
  are kept.

  `:cache` is a directory where what each file said is kept, by its
  text, for the next read of the same project: a file whose text is the
  same is not parsed again. A read only adds to what the files before
  it said, so a file's part is its own. What the files are read against
  (the program's modules, a case template's imports, the modules the
  code path holds, this module's code) keys the whole: where it moved,
  every file is read again.
  """
  @spec read(Argus.Design.Project.t(), MapSet.t(module()), cache: Path.t()) :: t()
  def read(project, program, opts \\ []) do
    ctx = %{
      program: program,
      suffixes: suffixes(program),
      case_imports: case_imports(project.tests)
    }

    cache = opts[:cache] && Path.join(opts[:cache], "sources-#{hash(project.root)}.etf")
    # Sorted: a set's term is not one order of its members.
    key =
      hash(
        {__MODULE__.module_info(:md5), Enum.sort(program), Enum.sort(ctx.case_imports),
         Enum.sort(available())}
      )

    ctx = Map.put(ctx, :kept, kept(cache, key))
    acc = Map.put(empty(), :parts, %{})

    acc =
      [project.root | Path.wildcard(Path.join(project.root, "{docs,guides}/**/*.md"))]
      |> Enum.flat_map(fn
        root when root == project.root -> Path.wildcard(Path.join(root, "*.md"))
        path -> [path]
      end)
      |> Enum.reduce(acc, fn path, acc ->
        part(acc, path, "doc", ctx, fn acc ->
          case File.read(path) do
            {:ok, text} ->
              acc
              |> operator_calls(text, ctx)
              |> markdown_refs(Path.relative_to(path, project.root), text, ctx)

            _ ->
              acc
          end
        end)
      end)

    acc = Enum.reduce(project.sources, acc, &read_dir(&1, "lib", ctx, &2))
    acc = Enum.reduce(project.tests, acc, &read_dir(&1, "test", ctx, &2))

    # `mix.exs` runs code of the program (a release step, a version).
    acc =
      [project.root | Path.wildcard(Path.join(project.root, "apps/*"))]
      |> Enum.map(&Path.join(&1, "mix.exs"))
      |> Enum.filter(&File.regular?/1)
      |> Enum.reduce(acc, fn path, acc ->
        part(acc, path, "lib", ctx, &read_elixir(path, "lib", ctx, &1))
      end)

    {parts, acc} = Map.pop!(acc, :parts)
    keep(cache, key, parts)
    %{acc | overridable: MapSet.union(acc.overridable, deps_overridable(project.root))}
  end

  defp empty do
    %{
      refs: MapSet.new(),
      entries: MapSet.new(),
      dynamic: MapSet.new(),
      tagged: MapSet.new(),
      rendered: MapSet.new(),
      self_applied: MapSet.new(),
      template_calls: MapSet.new(),
      doc_refs: MapSet.new(),
      doctests: MapSet.new(),
      hidden: MapSet.new(),
      overridable: MapSet.new(),
      unreadable: []
    }
  end

  # What `path` says, read as `scope` by `read`: kept from the read
  # before where its text is the same, and kept for the next.
  defp part(acc, path, scope, ctx, read) do
    case File.read(path) do
      {:ok, text} ->
        id = {path, scope}
        digest = :crypto.hash(:sha256, text)

        part =
          case ctx.kept do
            %{^id => {^digest, part}} -> part
            _ -> read.(empty())
          end

        acc |> merge(part) |> Map.update!(:parts, &Map.put(&1, id, {digest, part}))

      {:error, _} ->
        merge(acc, read.(empty()))
    end
  end

  defp merge(acc, part) do
    Enum.reduce(part, acc, fn
      {:unreadable, paths}, acc -> %{acc | unreadable: paths ++ acc.unreadable}
      {field, set}, acc -> Map.update!(acc, field, &MapSet.union(&1, set))
    end)
  end

  defp hash(term),
    do: Base.url_encode64(:crypto.hash(:sha256, :erlang.term_to_binary(term)), padding: false)

  # The parts a read before kept under `key`; none where it was of other
  # code or another program, or there is no cache.
  defp kept(nil, _key), do: %{}

  defp kept(file, key) do
    with {:ok, binary} <- File.read(file),
         {^key, parts} <- :erlang.binary_to_term(binary) do
      parts
    else
      _ -> %{}
    end
  rescue
    # A cache another version wrote, or a torn write: read again.
    ArgumentError -> %{}
  end

  defp keep(nil, _key, _parts), do: :ok

  defp keep(file, key, parts) do
    File.mkdir_p!(Path.dirname(file))
    tmp = file <> ".tmp"
    File.write!(tmp, :erlang.term_to_binary({key, parts}))
    File.rename!(tmp, file)
  end

  # The functions a dependency's `use` lets a module write over
  # (`defoverridable storage_dir: 2` in `Waffle.Definition.Storage`'s
  # `__using__`): the dependency calls them by name. Only the files that
  # say `defoverridable` are parsed.
  defp deps_overridable(root) do
    root
    |> Path.join("deps/*/lib/**/*.ex")
    |> Path.wildcard()
    |> Enum.flat_map(fn path ->
      with {:ok, text} <- File.read(path),
           true <- String.contains?(text, "defoverridable"),
           {:ok, ast} <- Code.string_to_quoted(text, emit_warnings: false) do
        overridables(ast)
      else
        _ -> []
      end
    end)
    |> MapSet.new()
  end

  defp overridables(ast) do
    {_, found} =
      Macro.prewalk(ast, {[], []}, fn
        {:defmodule, _, [{:__aliases__, _, parts}, [do: body]]}, {stack, found}
        when is_list(parts) ->
          module = Module.concat(Enum.filter(parts, &is_atom/1))
          {_, {_, inner}} = Macro.prewalk(body, {[module | stack], []}, &overridable_node/2)
          {:ok, {stack, inner ++ found}}

        node, acc ->
          {node, acc}
      end)

    elem(found, 1)
  end

  defp overridable_node({:defoverridable, _, [pairs]} = node, {[module | _] = stack, found})
       when is_list(pairs) do
    new = for {f, a} <- pairs, is_atom(f), is_integer(a), do: {module, f, a}
    {node, {stack, new ++ found}}
  end

  defp overridable_node(node, acc), do: {node, acc}

  # The program modules a case template's `using` block imports
  # (`import MyApp.Factory`), by the template's name: a test that `use`s
  # the template calls their functions unqualified.
  defp case_imports(dirs) do
    for dir <- dirs,
        path <- Path.wildcard(Path.join(dir, "**/*.{ex,exs}")),
        {:ok, text} <- [File.read(path)],
        String.contains?(text, "using"),
        {:ok, ast} <- [Code.string_to_quoted(text, emit_warnings: false)],
        {:defmodule, _, [{:__aliases__, _, parts}, [do: body]]} <- top_modules(ast),
        Enum.all?(parts, &is_atom/1),
        reduce: %{} do
      acc ->
        module = Module.concat(parts)
        st = %{module: module, aliases: %{}, suffixes: %{}, program: MapSet.new()}
        st = %{st | aliases: module_aliases(body, Map.put(st, :doc_aliases, %{}))}

        {_, imported} =
          Macro.prewalk(body, [], fn
            {:using, _, args} = node, found when is_list(args) ->
              {_, inner} =
                Macro.prewalk(args, found, fn
                  {:import, _, [target | _]} = n, f -> {n, [expand(target, st) | f]}
                  n, f -> {n, f}
                end)

              {node, inner}

            node, found ->
              {node, found}
          end)

        case Enum.filter(imported, &(is_atom(&1) and not is_nil(&1))) do
          [] -> acc
          modules -> Map.put(acc, module, modules)
        end
    end
  end

  defp top_modules({:__block__, _, exprs}), do: Enum.flat_map(exprs, &top_modules/1)
  defp top_modules({:defmodule, _, _} = node), do: [node]
  defp top_modules(_other), do: []

  defp read_dir(dir, scope, ctx, acc) do
    dir
    |> Path.join("**/*")
    |> Path.wildcard()
    |> Enum.filter(&(File.regular?(&1) and File.stat!(&1).size <= 1_000_000))
    |> Enum.reduce(acc, fn path, acc ->
      part(acc, path, scope, ctx, &read_file(path, scope, ctx, &1))
    end)
  end

  defp read_file(path, scope, ctx, acc) do
    case Path.extname(path) do
      ext when ext in [".ex", ".exs"] ->
        read_elixir(path, scope, ctx, acc)

      # A cuttlefish `.schema` is Erlang terms, its translations funs.
      ext when ext in [".erl", ".hrl", ".config", ".escript", ".schema"] ->
        read_erlang(path, scope, ctx, acc)

      ".src" ->
        if String.ends_with?(path, ".app.src"),
          do: read_erlang(path, scope, ctx, acc),
          else: read_text(path, scope, ctx, acc)

      ext when ext in [".eex", ".heex", ".sh", ".bat", ""] ->
        read_text(path, scope, ctx, acc)

      _other ->
        acc
    end
  end

  defp read_elixir(path, scope, ctx, acc) do
    with {:ok, text} <- File.read(path),
         {:ok, ast} <- Code.string_to_quoted(text, emit_warnings: false, file: path) do
      st = %{
        scope: scope,
        program: ctx.program,
        suffixes: ctx.suffixes,
        module: nil,
        aliases: %{},
        doc_aliases: %{},
        imports: [],
        case_imports: ctx.case_imports,
        acc: acc
      }

      walk(ast, st).acc |> operator_calls(text, ctx)
    else
      _ -> %{acc | unreadable: [path | acc.unreadable]}
    end
  rescue
    _ -> %{acc | unreadable: [path | acc.unreadable]}
  end

  # An operator's command in documentation (`bin/app eval
  # 'MyApp.Release.migrate()'`, `rpc "MyApp.Ops.drain()"`) calls the
  # function from outside the code.
  defp operator_calls(acc, text, ctx) do
    ~r/\b(?:eval|rpc)\s+["']?([A-Z][A-Za-z0-9_]*(?:\.[A-Z][A-Za-z0-9_]*)*)\.([a-z_][a-zA-Z0-9_]*[?!]?)/
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.reduce(acc, fn [alias, fun], acc ->
      case Map.get(ctx.suffixes, alias) do
        [module] -> ref(acc, module, String.to_atom(fun), "lib")
        _none_or_many -> acc
      end
    end)
  end

  # A guide's or a README's function (`` `MyApp.Repo.get/2` ``, or
  # `` `Repo.get` `` with the module named by a unique suffix and any
  # arity meant): what it names must exist, as in a doc. A changelog, a
  # release's notes and a migration guide name what a release removed,
  # on purpose.
  defp markdown_refs(acc, path, text, ctx) do
    if path
       |> Path.basename()
       |> String.upcase()
       |> String.starts_with?(~w[CHANGELOG CHANGES HISTORY NEWS RELEASE MIGRAT UPGRAD]),
       do: acc,
       else: guide_refs(acc, path, text, ctx)
  end

  defp guide_refs(acc, path, text, ctx) do
    acc
    |> elixir_guide_refs(path, text, ctx)
    |> erlang_guide_refs(path, text, ctx)
  end

  # `` `m:f/2` `` or `` `m:f` ``, of a program module named whole: a
  # call written out (`` `m:f(X)` ``) may be of a type (`m:t()`).
  defp erlang_guide_refs(acc, path, text, ctx) do
    ~r/`([a-z][a-zA-Z0-9_]*):([a-z][a-zA-Z0-9_]*)(?:\/(\d+))?`/
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.reduce(acc, fn [mod, fun | arity], acc ->
      module = String.to_atom(mod)

      if MapSet.member?(ctx.program, module) do
        arity =
          with [digits] when digits != "" <- arity,
               do: String.to_integer(digits),
               else: (_ -> nil)

        ref = {path, module, String.to_atom(fun), arity, nil}
        %{acc | doc_refs: MapSet.put(acc.doc_refs, ref)}
      else
        acc
      end
    end)
  end

  defp elixir_guide_refs(acc, path, text, ctx) do
    ~r/`([A-Z][A-Za-z0-9_]*(?:\.[A-Z][A-Za-z0-9_]*)*)\.([a-z_][a-zA-Z0-9_]*[?!]?)(?:\/(\d+))?`/
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.reduce(acc, fn [alias, fun | arity], acc ->
      case guide_module(alias, ctx) do
        [module] ->
          arity =
            with [digits] when digits != "" <- arity,
                 do: String.to_integer(digits),
                 else: (_ -> nil)

          ref = {path, module, String.to_atom(fun), arity, nil}
          %{acc | doc_refs: MapSet.put(acc.doc_refs, ref)}

        _none_or_many ->
          acc
      end
    end)
  end

  # A guide writes a module whole, or by a suffix of the program's
  # names; a name Elixir or a dependency already loads (`Code`, `Tuple`)
  # is that module, not a program module ending the same way.
  defp guide_module(alias, ctx) do
    loaded = Module.concat([alias])

    if not MapSet.member?(ctx.program, loaded) and module_exists?(loaded),
      do: [],
      else: Map.get(ctx.suffixes, alias, [])
  end

  # Text that is not Elixir: `Mod.fun` spellings, the module resolved
  # against the program's names by suffix where it is unambiguous.
  defp read_text(path, scope, ctx, acc) do
    case File.read(path) do
      {:ok, text} ->
        if String.valid?(text) do
          ~r/\b([A-Z][A-Za-z0-9_]*(?:\.[A-Z][A-Za-z0-9_]*)*)\.([a-z_][a-zA-Z0-9_]*[?!]?)/
          |> Regex.scan(text, capture: :all_but_first)
          |> Enum.reduce(acc, fn [alias, fun], acc ->
            case Map.get(ctx.suffixes, alias) do
              [module] -> ref(acc, module, String.to_atom(fun), scope)
              _none_or_many -> acc
            end
          end)
        else
          acc
        end

      _ ->
        acc
    end
  end

  # ---------------------------------------------------------------------------
  # Erlang
  # ---------------------------------------------------------------------------

  defp read_erlang(path, scope, ctx, acc) do
    with {:ok, text} <- File.read(path),
         {:ok, tokens, _end} <-
           :erl_scan.string(String.to_charlist(text), 1, [:text, :return_comments]) do
      st = %{module: nil, scopes: [scope], program: ctx.program, form?: true, hide?: false}
      tokens = Enum.map(tokens, &erlang_token/1)
      acc = erlang_walk(tokens, st, acc)
      erlang_forms(tokens, text, scope, ctx, acc)
    else
      _ -> %{acc | unreadable: [path | acc.unreadable]}
    end
  end

  # A token as `{kind, value}`: an atom's name, a var's, a punctuation's.
  defp erlang_token({:atom, _, atom}), do: {:atom, atom}
  defp erlang_token({:var, _, var}), do: {:var, var}
  defp erlang_token({:integer, _, n}), do: {:integer, n}
  defp erlang_token({:comment, _, text}), do: {:comment, List.to_string(text)}
  defp erlang_token({kind, _, _value}), do: {kind, nil}
  defp erlang_token({punct, _}), do: {punct, nil}

  defp erlang_walk([], _st, acc), do: acc

  defp erlang_walk([{:dot, _} | rest], st, acc), do: erlang_walk(rest, %{st | form?: true}, acc)

  # An edoc tag that keeps what it documents out of the docs.
  defp erlang_walk([{:comment, text} | rest], st, acc) do
    if Regex.match?(~r/^\s*%+\s*@(private|hidden)\b/, text),
      do: erlang_walk(rest, %{st | hide?: true}, acc),
      else: erlang_walk(rest, st, acc)
  end

  defp erlang_walk([{:-, _}, {:atom, :module}, {:"(", _}, {:atom, module} | rest], st, acc) do
    acc = if st.hide?, do: hide(acc, module), else: acc
    erlang_walk(rest, %{st | module: module, hide?: false, form?: false}, acc)
  end

  # `-doc false.`, `-moduledoc(false).`
  defp erlang_walk([{:-, _}, {:atom, doc} | rest], st, acc) when doc in [:doc, :moduledoc] do
    case Enum.drop_while(rest, &(elem(&1, 0) == :"(")) do
      [{:atom, false} | rest] when doc == :doc ->
        erlang_walk(rest, %{st | hide?: true, form?: false}, acc)

      [{:atom, false} | rest] ->
        erlang_walk(rest, %{st | form?: false}, hide(acc, st.module))

      rest ->
        erlang_walk(rest, %{st | form?: false}, acc)
    end
  end

  # A function's first clause: the tag before it hides it.
  defp erlang_walk([{:atom, name}, {:"(", _} | rest], %{form?: true} = st, acc) do
    acc =
      if st.hide? and st.module, do: hide(acc, {st.module, name, arity(rest)}), else: acc

    erlang_walk(rest, %{st | form?: false, hide?: false}, acc)
  end

  # `-ifdef(TEST)` ... `-endif`: the code of a test build.
  defp erlang_walk([{:-, _}, {:atom, directive}, {:"(", _}, {_, macro} | rest], st, acc)
       when directive in [:ifdef, :ifndef] do
    scope =
      if directive == :ifdef and macro in [:TEST, :EUNIT],
        do: "test",
        else: hd(st.scopes)

    erlang_walk(rest, %{st | scopes: [scope | st.scopes]}, acc)
  end

  # `if` and `else` are reserved words, which erl_scan gives as their
  # own tokens.
  defp erlang_walk([{:-, _}, {:if, _} | rest], st, acc),
    do: erlang_walk(rest, %{st | scopes: [hd(st.scopes) | st.scopes]}, acc)

  defp erlang_walk([{:-, _}, {:else, _} | rest], %{scopes: [_, parent | _] = s} = st, acc),
    do: erlang_walk(rest, %{st | scopes: [parent | tl(s)]}, acc)

  defp erlang_walk([{:-, _}, {:atom, :elif} | rest], %{scopes: [_, parent | _] = s} = st, acc),
    do: erlang_walk(rest, %{st | scopes: [parent | tl(s)]}, acc)

  defp erlang_walk([{:-, _}, {:atom, :endif} | rest], %{scopes: [_, _ | _] = s} = st, acc),
    do: erlang_walk(rest, %{st | scopes: tl(s)}, acc)

  # `logger:add_handler(Id, Mod, Config)`: `logger` calls the handler's
  # callbacks.
  defp erlang_walk(
         [
           {:atom, :logger},
           {:":", _},
           {:atom, :add_handler},
           {:"(", _},
           _id,
           {:",", _},
           {:atom, m} | rest
         ],
         st,
         acc
       ) do
    acc = Enum.reduce(@logger_handler, acc, &erlang_ref(&2, st, m, &1))
    erlang_walk(rest, st, acc)
  end

  # `gen_server:start_link(..., ?MODULE, ...)`: the module started is the
  # behaviour's, `-behaviour` or not; `sys:handle_system_msg(..., ?MODULE,
  # ...)` is `sys` calling the module's system callbacks.
  defp erlang_walk([{:atom, b}, {:":", _}, {:atom, start}, {:"(", _} | rest], st, acc)
       when (b in [:gen_server, :gen_statem, :gen_fsm, :gen_event, :supervisor] and
               start in [:start, :start_link, :start_monitor, :add_handler, :add_sup_handler]) or
              (b == :sys and start == :handle_system_msg) do
    started =
      for module <- started_modules(rest, st, 0, []),
          MapSet.member?(st.program, module),
          do: {module, b}

    erlang_walk(rest, st, %{acc | tagged: MapSet.union(acc.tagged, MapSet.new(started))})
  end

  # `-import(m, [f/1, g/2]).`: the module's unqualified calls of them.
  defp erlang_walk([{:-, _}, {:atom, :import}, {:"(", _}, {:atom, m}, {:",", _} | rest], st, acc) do
    {names, rest} = Enum.split_while(rest, &(elem(&1, 0) != :dot))
    acc = for({:atom, f} <- names, reduce: acc, do: (acc -> erlang_ref(acc, st, m, f)))
    erlang_walk(rest, %{st | form?: false}, acc)
  end

  # A `:logger` formatter, `formatter => {Mod, Config}` or `{formatter,
  # {Mod, Config}}`: `:logger` calls its `format/2` and `check_config/1`.
  defp erlang_walk([{:atom, :formatter}, {sep, _}, {:"{", _}, {:atom, m} | rest], st, acc)
       when sep in [:",", :"=>", :":="] do
    acc = Enum.reduce([:format, :check_config], acc, &erlang_ref(&2, st, m, &1))
    erlang_walk(rest, st, acc)
  end

  # Under `-ifdef(TEST)` in the program's own source, an unqualified call
  # is a test's call of the module's function: the build the review
  # reads holds no such call.
  defp erlang_walk(
         [{:atom, f}, {:"(", _} | rest],
         %{scopes: ["test" | _], form?: false} = st,
         acc
       )
       when not is_nil(st.module),
       do: erlang_walk(rest, st, erlang_ref(acc, st, st.module, f))

  # `fun m:f/a`, `m:f(`.
  defp erlang_walk([{:fun, _}, {:atom, m}, {:":", _}, {:atom, f} | rest], st, acc),
    do: erlang_walk(rest, st, erlang_ref(acc, st, m, f))

  defp erlang_walk([{:atom, m}, {:":", _}, {:atom, f}, {:"(", _} | rest], st, acc),
    do: erlang_walk(rest, st, erlang_ref(acc, st, m, f))

  # `?MODULE:f(`.
  defp erlang_walk([{:"?", _}, {:var, :MODULE}, {:":", _}, {:atom, f} | rest], st, acc),
    do: erlang_walk(rest, st, erlang_ref(acc, st, st.module, f))

  # `spawn_link(?MODULE, f, ...)`, `{?MODULE, f, ...}`.
  defp erlang_walk(
         [{open, _}, {:"?", _}, {:var, :MODULE}, {:",", _}, {:atom, f}, {next, _} | rest],
         st,
         acc
       )
       when open in [:"{", :"(", :","] and next in [:",", :"}", :")"],
       do: erlang_walk([{next, nil} | rest], st, erlang_ref(acc, st, st.module, f))

  # `{m, f, ...}`, `apply(m, f, ...)`, `spawn(Node, m, f, ...)`: a module
  # of the program and a name after it.
  defp erlang_walk([{open, _}, {:atom, m}, {:",", _}, {:atom, f}, {next, _} | rest], st, acc)
       when open in [:"{", :"(", :","] and next in [:",", :"}", :")"] do
    acc = if MapSet.member?(st.program, m), do: erlang_ref(acc, st, m, f), else: acc
    # `{Hook, Mod, Fun, Arity}`: the name may be the next pair's module.
    erlang_walk([{:",", nil}, {:atom, f}, {next, nil} | rest], st, acc)
  end

  # `Mod:f(...)`, `apply(Mod, f, ...)`: a call through a module held in
  # a variable names the function, not its module.
  defp erlang_walk([{:var, v}, {:":", _}, {:atom, f}, {:"(", _} | rest], st, acc)
       when v != :MODULE,
       do: erlang_walk(rest, st, dynamic(acc, f, arity(rest), hd(st.scopes)))

  defp erlang_walk(
         [{:atom, :apply}, {:"(", _}, {:var, _}, {:",", _}, {:atom, f}, {:",", _} | rest],
         st,
         acc
       ),
       do: erlang_walk(rest, st, dynamic(acc, f, nil, hd(st.scopes)))

  defp erlang_walk([_ | rest], st, acc), do: erlang_walk(rest, %{st | form?: false}, acc)

  # The modules among a call's arguments: `?MODULE` and atoms.
  defp started_modules([{:")", _} | _], _st, 0, found), do: found
  defp started_modules([], _st, _depth, found), do: found

  defp started_modules([{:"?", _}, {:var, :MODULE} | rest], st, 0, found),
    do: started_modules(rest, st, 0, [st.module | found])

  defp started_modules([{:atom, m} | rest], st, 0, found),
    do: started_modules(rest, st, 0, [m | found])

  defp started_modules([{open, _} | rest], st, depth, found)
       when open in [:"(", :"[", :"{", :"<<"],
       do: started_modules(rest, st, depth + 1, found)

  defp started_modules([{close, _} | rest], st, depth, found)
       when close in [:")", :"]", :"}", :">>"],
       do: started_modules(rest, st, depth - 1, found)

  defp started_modules([_ | rest], st, depth, found), do: started_modules(rest, st, depth, found)

  # A function called through a module held in a value, by name, and by
  # arity where the call shows it.
  defp dynamic(acc, fun, arity, scope),
    do: %{acc | dynamic: MapSet.put(acc.dynamic, {fun, arity, scope})}

  # What a module's function forms say of its own functions, beside the
  # calls the beam holds: an atom no call or remote name follows names a
  # function of the module something calls by it (a gen_statem's state,
  # `{next_state, leader, ...}`; a cowboy content handler, `{<<"text/html">>,
  # to_html}`; a local `fun f/2` handed on). A tuple tagged by a module
  # (`{cowboy_rest, Req, State}`) makes the module that behaviour's, if it
  # is one; and including eunit gives the module a `test/0` eunit calls.
  defp erlang_forms(tokens, text, scope, ctx, acc) do
    module =
      Enum.find_value(Enum.chunk_every(tokens, 4, 1), fn
        [{:-, _}, {:atom, :module}, {:"(", _}, {:atom, m}] -> m
        _ -> nil
      end)

    if module && MapSet.member?(ctx.program, module) do
      forms =
        tokens
        |> Enum.reject(&match?({:comment, _}, &1))
        |> Enum.chunk_by(&match?({:dot, _}, &1))
        |> Enum.reject(&match?([{:-, _} | _], &1))

      defined = for [{:atom, name}, {:"(", _} | _] <- forms, into: MapSet.new(), do: name

      own = {module, defined, ctx.program}
      acc = Enum.reduce(forms, acc, &own_names(&1, nil, own, scope, &2))

      acc =
        if Regex.match?(~r/-include(_lib)?\(\s*"[^"]*eunit\.hrl"/, text),
          do: %{acc | entries: MapSet.put(acc.entries, {module, :test, 0})},
          else: acc

      acc
    else
      acc
    end
  end

  # `prev` is the kind of the token before, or the other program module
  # an atom names just before a comma (`spawn(other, f, [])`, whose `f`
  # is `other`'s).
  defp own_names([{:atom, a}, next | rest], prev, {module, defined, program} = own, scope, acc) do
    named? = prev not in [:":", :"#", :., :other] and elem(next, 0) not in [:"(", :":", :=]

    acc =
      if prev == :"{" and elem(next, 0) not in [:"(", :":"],
        do: %{acc | tagged: MapSet.put(acc.tagged, {module, a})},
        else: acc

    acc = if named? and MapSet.member?(defined, a), do: ref(acc, module, a, scope), else: acc

    case next do
      {:",", _} when a != module ->
        if MapSet.member?(program, a),
          do: own_names(rest, :other, own, scope, acc),
          else: own_names([next | rest], :atom, own, scope, acc)

      _ ->
        own_names([next | rest], :atom, own, scope, acc)
    end
  end

  defp own_names([{kind, _} | rest], _prev, own, scope, acc),
    do: own_names(rest, kind, own, scope, acc)

  defp own_names([], _prev, _module, _scope, acc), do: acc

  defp hide(acc, nil), do: acc
  defp hide(acc, what), do: %{acc | hidden: MapSet.put(acc.hidden, what)}

  # The arguments of a head whose `(` is behind: the commas at its depth.
  defp arity([{:")", _} | _]), do: 0
  defp arity(tokens), do: arity(tokens, 0, 0)

  defp arity([{:")", _} | _], 0, commas), do: commas + 1
  defp arity([{:",", _} | rest], 0, commas), do: arity(rest, 0, commas + 1)

  defp arity([{open, _} | rest], depth, commas) when open in [:"(", :"[", :"{", :"<<"],
    do: arity(rest, depth + 1, commas)

  defp arity([{close, _} | rest], depth, commas) when close in [:")", :"]", :"}", :">>"],
    do: arity(rest, depth - 1, commas)

  defp arity([_ | rest], depth, commas), do: arity(rest, depth, commas)
  defp arity([], _depth, commas), do: commas + 1

  defp erlang_ref(acc, %{scopes: [scope | _]} = st, module, fun) do
    if MapSet.member?(st.program, module) do
      ref(acc, module, fun, scope)
    else
      acc
    end
  end

  defp suffixes(program) do
    for module <- program,
        parts = module |> inspect() |> String.split("."),
        n <- 1..length(parts),
        reduce: %{} do
      acc -> Map.update(acc, parts |> Enum.take(-n) |> Enum.join("."), [module], &[module | &1])
    end
  end

  # ---------------------------------------------------------------------------
  # The walk
  # ---------------------------------------------------------------------------

  # A list of expressions: each one's aliases and imports hold for the
  # ones after it in the same block.
  defp walk({:__block__, _, exprs}, st), do: walk_seq(exprs, st)

  # `x |> f(a)` is read as the call it makes, `f(x, a)`: its arity is
  # the function's.
  defp walk({:|>, _, [left, {name, _, args} = right]} = node, st)
       when is_list(args) and name not in [:__aliases__, :__MODULE__, :fn, :&] do
    walk(Macro.pipe(left, right, 0), st)
  rescue
    ArgumentError -> walk_children(node, st)
  end

  # A module nested in another is named under it, and its first segment
  # is an alias in the enclosing module (`defmodule Bar.Baz` in `Foo`
  # is `Foo.Bar.Baz`, and `Bar` names `Foo.Bar` there).
  defp walk({:defmodule, _, [{:__aliases__, _, [first | _] = parts}, [do: body]]}, st)
       when is_atom(first) and not is_nil(st.module) do
    module = Module.concat([st.module | parts])
    outer = put_alias(st, first, Module.concat(st.module, first))
    inner = %{outer | module: module}
    inner = walk(body, %{inner | doc_aliases: module_aliases(body, inner)})
    %{outer | acc: inner.acc}
  end

  defp walk({:defmodule, _, [name, [do: body]]}, st) do
    inner = %{st | module: expand(name, st)}
    inner = walk(body, %{inner | doc_aliases: module_aliases(body, inner)})
    %{st | acc: inner.acc}
  end

  # A test's `doctest Mod` (`only:`, `except:`) runs the examples in
  # `Mod`'s docs: each function it runs must stay public.
  defp walk({:doctest, _, [target | rest]} = node, %{scope: "test"} = st) do
    st = walk_children(node, st)
    opts = with [opts] when is_list(opts) <- rest, do: opts, else: (_ -> [])
    pairs = fn list -> for {f, a} <- List.wrap(list), is_atom(f), is_integer(a), do: {f, a} end

    case expand(target, st) do
      module when is_atom(module) and not is_nil(module) ->
        only = if Keyword.has_key?(opts, :only), do: pairs.(opts[:only]), else: :all
        doctest = {module, only, pairs.(opts[:except])}
        put_in(st.acc.doctests, MapSet.put(st.acc.doctests, doctest))

      _ ->
        st
    end
  end

  defp walk({:alias, _, [target | rest]}, st) do
    Enum.reduce(aliases(target, rest, st), st, fn {as, module}, st ->
      put_alias(st, as, module)
    end)
  end

  # `import M, only: [f: 1]` names `M.f` whether or not it is called.
  defp walk({:import, _, [target | rest]}, st) do
    case expand(target, st) do
      module when is_atom(module) and not is_nil(module) ->
        only =
          with [opts] when is_list(opts) <- rest,
               only when is_list(only) <- opts[:only],
               do: only,
               else: (_ -> [])

        st =
          Enum.reduce(only, st, fn
            {fun, _arity}, st when is_atom(fun) -> ref_st(st, module, fun)
            _other, st -> st
          end)

        %{st | imports: [module | st.imports]}

      _ ->
        st
    end
  end

  # A module a plug is handed (`plug Authorize, Policy`, or in a list of
  # options) is the plug's to call, by names it computes: any of its
  # functions.
  defp walk({:plug, _, [_plug, options]} = node, st) do
    st = walk_children(node, st)

    options
    |> List.wrap()
    |> Enum.flat_map(fn
      {:__aliases__, _, _} = option -> [expand(option, st)]
      _other -> []
    end)
    |> Enum.filter(&MapSet.member?(st.program, &1))
    |> Enum.reduce(st, fn module, st ->
      put_in(st.acc.self_applied, MapSet.put(st.acc.self_applied, module))
    end)
  end

  # An option keyed by a function's name and given a module
  # (`metrics: MyAppWeb.Telemetry`) is the library asking for that
  # module's function of the name; a mock (`{Mod, [], [fun: fn ...]}`)
  # stands in for the functions it names.
  defp walk({key, {:__aliases__, _, _} = target} = node, st) when is_atom(key) do
    st = walk_children(node, st)
    ref_st(st, expand(target, st), key)
  end

  defp walk({:{}, _, [{:__aliases__, _, _} = target, opts, [{fun, _} | _] = funs]} = node, st)
       when is_list(opts) and is_atom(fun) do
    st = walk_children(node, st)
    module = expand(target, st)

    Enum.reduce(funs, st, fn
      {fun, _}, st when is_atom(fun) -> ref_st(st, module, fun)
      _other, st -> st
    end)
  end

  # `use M, :name` applies `M.name/0` at compile time (Phoenix's web module).
  defp walk({:use, _, [target, name]} = node, st) when is_atom(name) do
    st = walk_children(node, st)
    module = expand(target, st)
    if is_atom(module), do: ref_st(st, module, name), else: st
  end

  # `use MyApp.DataCase` imports what the case template's `using` does.
  defp walk({:use, _, [target | _]} = node, st) do
    st = walk_children(node, st)
    %{st | imports: Map.get(st.case_imports, expand(target, st), []) ++ st.imports}
  end

  # `defoverridable storage_dir: 2` in a macro's `quote`: the macro's
  # module calls the functions a user writes over.
  defp walk({:defoverridable, _, [pairs]} = node, st)
       when is_list(pairs) and not is_nil(st.module) do
    st = walk_children(node, st)
    new = for {f, a} <- pairs, is_atom(f), is_integer(a), do: {st.module, f, a}
    put_in(st.acc.overridable, MapSet.union(st.acc.overridable, MapSet.new(new)))
  end

  # A remote call or capture: `Mod.fun(args)`, `&Mod.fun/1`. A call
  # through a module held in a value (`state.repo.list(...)`,
  # `impl().put(...)`) names the function but not its module; a field
  # read (`state.repo`) is no call.
  defp walk({{:., _, [target, fun]}, meta, args} = node, st) when is_atom(fun) do
    st = walk_children(node, st)

    st = named_in_args(st, expand(target, st), fun, args)

    case target do
      {:__aliases__, _, _} ->
        ref_st(st, expand(target, st), fun)

      # `__MODULE__.f` (a capture handed to a macro's options, a call in
      # a `quote`) names the module's own function where the beam may
      # not call it.
      {:__MODULE__, _, _} ->
        ref_st(st, st.module, fun)

      atom when is_atom(atom) ->
        st

      _value when is_list(args) ->
        if meta[:no_parens],
          do: st,
          else: %{st | acc: dynamic(st.acc, fun, length(args), st.scope)}

      _ ->
        st
    end
  end

  # Phoenix renders a template by calling the view's function of its
  # name: `render(conn, :index, ...)` and, piped, `render("index.json")`
  # call `index/1`.
  defp walk({:render, _, [_ | _] = args} = node, st) do
    st = walk_children(node, st)

    # Piped, the connection is the first of three.
    args
    |> Enum.take(3)
    |> Enum.map(&template_name/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.reduce(st, fn name, st ->
      put_in(st.acc.rendered, MapSet.put(st.acc.rendered, name))
    end)
  end

  # `{Mod, :fun, args}` and `{Mod, :fun}`: a function named in data.
  # A module followed by an atom in a tuple names a function in data:
  # `{M, :f, args}`, `{M, :f}`, `{:custom, M, :f, []}`, and the same of
  # `__MODULE__` (`plug Plug.Telemetry, log: {__MODULE__, :level, []}`).
  defp walk({:{}, _, elements} = node, st) do
    st = walk_children(node, st)

    # A `:logger` handler in configuration: `{:handler, id, Mod, config}`.
    st =
      case elements do
        [:handler, _id, handler, _config] ->
          Enum.reduce(@logger_handler, st, &ref_st(&2, expand(handler, st), &1))

        _ ->
          st
      end

    tuple_refs(elements, st)
  end

  defp walk({{kind, _, _} = first, second} = node, st)
       when kind in [:__aliases__, :__MODULE__, :unquote] and is_atom(second) do
    st = walk_children(node, st)
    tuple_refs([first, second], st)
  end

  defp walk({:__aliases__, _, _}, st), do: st

  # `apply(__MODULE__, name, args)` with a name computed at run time (an
  # action from the request, a mailer from a job's arguments) may call
  # any of the module's functions; one interpolated (`:"#{kind}_relation"`)
  # any whose name it can spell.
  defp walk({:apply, _, [{:__MODULE__, _, _}, name, _args]} = node, st) when not is_atom(name) do
    st = walk_children(node, st)
    applied = if pattern = name_pattern(name), do: {st.module, pattern}, else: st.module

    if st.module,
      do: put_in(st.acc.self_applied, MapSet.put(st.acc.self_applied, applied)),
      else: st
  end

  # A `~H` template's calls of its module's functions (`{xp_text(@n)}`):
  # the sigil is text until Phoenix compiles it.
  defp walk({:sigil_H, _, [{:<<>>, _, parts}, _modifiers]}, st) do
    text = parts |> Enum.filter(&is_binary/1) |> Enum.join()

    calls =
      for [fun] <-
            Regex.scan(~r/(?<![\w.:@])([a-z_][a-zA-Z0-9_]*[?!]?)\(/, text,
              capture: :all_but_first
            ),
          st.module,
          do: {st.module, String.to_atom(fun)}

    put_in(st.acc.template_calls, MapSet.union(st.acc.template_calls, MapSet.new(calls)))
  end

  # A function a doc names (`` `MyApp.Repo.get/2` ``, `` `get/2` ``):
  # what it names must exist.
  defp walk({:@, _, [{attr, _, [doc]}]} = node, st) when attr in [:doc, :moduledoc, :typedoc] do
    st = walk_children(node, st)

    case doc_text(doc) do
      nil -> st
      text -> put_in(st.acc.doc_refs, MapSet.union(st.acc.doc_refs, doc_refs(text, st)))
    end
  end

  # An unqualified call may be an imported function's.
  defp walk({name, _, args} = node, st) when is_atom(name) and is_list(args) do
    st = walk_children(node, st) |> named_in_args(nil, name, args)
    Enum.reduce(st.imports, st, &ref_st(&2, &1, name))
  end

  defp walk(node, st), do: walk_children(node, st)

  # Arguments that name a function the callee calls: a module and an
  # atom side by side (`spawn(M, :f, args)`, `Task.Supervisor.start_child(
  # sup, M, :f, args)`, `:rpc.call(node, M, :f, args)`); an action handed
  # to a plug's `call` (`Controller.call(conn, :show)`); a `:logger`
  # handler, whose callbacks `:logger` calls.
  defp named_in_args(st, module, fun, args) when is_list(args) do
    st = adjacent_refs(args, st)

    case {module, fun, args} do
      {_, :call, [_conn, action]} when is_atom(action) and not is_nil(module) ->
        ref_st(st, module, action)

      # `apply(mod, :f, args)` through a module held in a value.
      {m, :apply, [target, f, _args]}
      when m in [nil, Kernel, :erlang] and is_atom(f) and not is_nil(f) ->
        case target do
          {kind, _, _} when kind in [:__aliases__, :__MODULE__] -> st
          atom when is_atom(atom) -> st
          _value -> %{st | acc: dynamic(st.acc, f, applied_arity(args), st.scope)}
        end

      {:logger, :add_handler, [_id, handler | _]} ->
        Enum.reduce(@logger_handler, st, &ref_st(&2, expand(handler, st), &1))

      _ ->
        st
    end
  end

  defp named_in_args(st, _module, _fun, _args), do: st

  # The names an interpolated atom can spell, as a regex's source: its
  # text, and anything where it interpolates. `nil` for a name it does
  # not spell in part.
  defp name_pattern({:unquote, _, [inner]}), do: name_pattern(inner)

  defp name_pattern({{:., _, [:erlang, :binary_to_atom]}, _, [{:<<>>, _, parts}, :utf8]}),
    do: parts_pattern(parts)

  defp name_pattern({{:., _, [{:__aliases__, _, [:String]}, to]}, _, [{:<<>>, _, parts}]})
       when to in [:to_atom, :to_existing_atom],
       do: parts_pattern(parts)

  defp name_pattern(_other), do: nil

  defp parts_pattern(parts) do
    if Enum.any?(parts, &(is_binary(&1) and &1 != "")) do
      "^" <> Enum.map_join(parts, &if(is_binary(&1), do: Regex.escape(&1), else: ".*")) <> "$"
    end
  end

  defp applied_arity([_target, _f, list]) when is_list(list), do: length(list)
  defp applied_arity(_args), do: nil

  defp adjacent_refs([{kind, _, _} = target, fun | rest], st)
       when kind in [:__aliases__, :__MODULE__, :unquote] and is_atom(fun) and not is_nil(fun) and
              not is_boolean(fun) do
    adjacent_refs([fun | rest], ref_st(st, expand(target, st), fun))
  end

  defp adjacent_refs([_ | rest], st), do: adjacent_refs(rest, st)
  defp adjacent_refs([], st), do: st

  defp doc_text(text) when is_binary(text), do: text

  defp doc_text({sigil, _, [{:<<>>, _, parts}, _]}) when sigil in [:sigil_S, :sigil_s],
    do: parts |> Enum.filter(&is_binary/1) |> Enum.join()

  defp doc_text({:<<>>, _, parts}), do: parts |> Enum.filter(&is_binary/1) |> Enum.join()
  defp doc_text(_other), do: nil

  # Backquoted references, not a type's (`t:`) or a callback's (`c:`),
  # and only to the program's modules.
  defp doc_refs(text, st) do
    found =
      Regex.scan(
        ~r/`(\w:)?(?:([A-Z][A-Za-z0-9_]*(?:\.[A-Z][A-Za-z0-9_]*)*)\.)?([a-z_][a-zA-Z0-9_]*[?!]?)\/(\d+)`/,
        text,
        capture: :all_but_first
      )

    # An unqualified reference may be to a module the doc names
    # qualified (`` `DS.data_table/1` ``, then `` `data_table/1` ``) or
    # to an import: the module it is read against first, then those.
    named = for [_, alias, _, _] <- found, alias != "", uniq: true, do: doc_module(alias, st)

    for [prefix, alias, fun, arity] <- found,
        prefix == "",
        st.module,
        module = doc_module(alias, st),
        MapSet.member?(st.program, module),
        into: MapSet.new() do
      also = if alias == "", do: Enum.uniq(named ++ st.imports) -- [module], else: nil
      {st.module, module, String.to_atom(fun), String.to_integer(arity), also}
    end
  end

  defp doc_module("", st), do: st.module

  # A doc names a module by an alias of its module, wherever in the
  # module the alias is written (docs come before the aliases), or by its
  # whole name; never by a guess from a suffix, which would read a user's
  # `Endpoint` as the program's.
  defp doc_module(alias, st) do
    [first | rest] = parts = alias |> String.split(".") |> Enum.map(&String.to_atom/1)

    case Map.get(st.aliases, first) || Map.get(st.doc_aliases, first) do
      nil -> Module.concat(parts)
      module -> Module.concat([module | rest])
    end
  end

  # The aliases a module's body writes at its top level.
  defp module_aliases(body, st) do
    exprs =
      case body do
        {:__block__, _, exprs} -> exprs
        expr -> [expr]
      end

    for {:alias, _, [target | rest]} <- exprs,
        {as, module} <- aliases(target, rest, st),
        into: %{},
        do: {if(is_binary(as), do: String.to_atom(as), else: as), module}
  end

  defp tuple_refs([{kind, _, _} = target, fun | rest], st)
       when kind in [:__aliases__, :__MODULE__, :unquote] and is_atom(fun) and not is_nil(fun) do
    tuple_refs(rest, ref_st(st, expand(target, st), fun))
  end

  defp tuple_refs([_ | rest], st), do: tuple_refs(rest, st)
  defp tuple_refs([], st), do: st

  defp template_name(name) when is_atom(name) and name not in [nil, true, false], do: name

  defp template_name(name) when is_binary(name),
    do: name |> String.split(".") |> hd() |> String.to_atom()

  defp template_name(_other), do: nil

  defp walk_seq(exprs, st) do
    Enum.reduce(exprs, st, fn expr, st -> walk(expr, st) end)
  end

  # Children are walked in a scope of their own: an alias inside a
  # function body holds there, not after it.
  defp walk_children(node, st) do
    children =
      case node do
        {_, _, args} when is_list(args) -> [elem(node, 0) | args]
        {a, b} -> [a, b]
        list when is_list(list) -> list
        _ -> []
      end

    inner = Enum.reduce(children, st, fn child, st -> walk(child, st) end)
    %{st | acc: inner.acc}
  end

  defp ref_st(st, module, fun) do
    # A module's qualified call to itself counts: outside a `quote` the
    # beam has it too, and inside one it runs in another module.
    cond do
      not is_atom(module) or is_nil(module) ->
        st

      not MapSet.member?(st.program, module) ->
        st

      true ->
        %{st | acc: ref(st.acc, module, fun, st.scope)}
    end
  end

  defp ref(acc, module, fun, scope), do: %{acc | refs: MapSet.put(acc.refs, {module, fun, scope})}

  # ---------------------------------------------------------------------------
  # Aliases
  # ---------------------------------------------------------------------------

  defp aliases({{:., _, [base, :{}]}, _, inner}, _rest, st) do
    prefix = expand(base, st)

    for {:__aliases__, _, parts} <- inner,
        is_atom(prefix),
        do: {List.last(parts), Module.concat([prefix | parts])}
  end

  defp aliases(target, rest, st) do
    module = expand(target, st)

    as =
      case rest do
        [opts] when is_list(opts) ->
          case Keyword.get(opts, :as) do
            {:__aliases__, _, [as]} -> as
            _ -> nil
          end

        _ ->
          nil
      end

    if is_atom(module) and not is_nil(module),
      do: [{as || module |> Module.split() |> List.last() |> String.to_atom(), module}],
      else: []
  rescue
    _ -> []
  end

  defp put_alias(st, as, module) when is_binary(as), do: put_alias(st, String.to_atom(as), module)
  defp put_alias(st, as, module), do: %{st | aliases: Map.put(st.aliases, as, module)}

  defp expand({:__aliases__, _, [{:__MODULE__, _, _} | rest]}, st) when not is_nil(st.module),
    do: Module.concat([st.module | rest])

  # An alias a `use` brought in (`use MyAppWeb, :controller` aliasing
  # `MyApp.Policies`) is invisible to the syntax: a name that is none of
  # the program's modules is read as the one module whose name ends in
  # it, where there is exactly one and no module of the name exists
  # (`String` is Elixir's, not `MyApp.Type.String`).
  defp expand({:__aliases__, _, [first | rest] = parts}, st) when is_atom(first) do
    module =
      case Map.fetch(st.aliases, first) do
        {:ok, module} -> Module.concat([module | rest])
        :error -> Module.concat(parts)
      end

    with false <- MapSet.member?(st.program, module),
         false <- module_exists?(module),
         true <- Enum.all?(parts, &is_atom/1),
         [only] <- Map.get(st.suffixes, Enum.map_join(parts, ".", &Atom.to_string/1)) do
      only
    else
      _ -> module
    end
  end

  defp expand({:__MODULE__, _, _}, st), do: st.module
  # In a `quote`, `unquote(__MODULE__)` is the module that writes it.
  defp expand({:unquote, _, [{:__MODULE__, _, _}]}, st), do: st.module
  defp expand(atom, _st) when is_atom(atom), do: atom
  defp expand(_other, _st), do: nil

  # A module the code path holds under exactly its name. Loading a
  # guessed name is no test on a case-insensitive file system, where
  # `PRESUBMIT` finds `Presubmit.beam` and fails to load it.
  defp module_exists?(module) do
    :erlang.module_loaded(module) or MapSet.member?(available(), Atom.to_string(module))
  end

  defp available do
    # Kept for the code path it was read from: one run appends the
    # project's to it.
    key = {__MODULE__, :available, :erlang.phash2(:code.get_path())}

    case :persistent_term.get(key, nil) do
      nil ->
        names =
          MapSet.new(:code.all_available(), fn {name, _file, _loaded} -> to_string(name) end)

        :persistent_term.put(key, names)
        names

      names ->
        names
    end
  end
end
