defmodule Argus.Design.Config do
  @moduledoc """
  What a project's configuration sets, read from its syntax: the keys of
  the application environment each `config/*.exs` file writes (Mix's
  `config :app, key: value` and `config :app, Key, opts`), and each
  Erlang `config/*.config` (a `sys.config`'s `{app, [{key, value}]}`);
  and the keys the project's own code reads at compile time, which Mix
  records in each application's `.app` file (`compile_env`).

  A file is parsed, never run: a key set under a condition
  (`if config_env() == :prod`) is set, and a file `import_config`
  brings is read where it lies, under `config/`. A file that does not
  parse says nothing.
  """

  @typedoc "A key a file sets: the application, the key, the file (from the root) and its line."
  @type set :: {atom(), atom(), Path.t(), pos_integer()}

  @doc "The keys the configuration files of the project at `root` set, for any application."
  @spec sets(Path.t()) :: [set()]
  def sets(root) do
    files =
      Path.wildcard(Path.join(root, "config/**/*.{exs,config}")) ++
        Path.wildcard(Path.join(root, "apps/*/config/**/*.{exs,config}"))

    files
    |> Enum.sort()
    |> Enum.flat_map(fn file ->
      relative = Path.relative_to(file, root)

      case Path.extname(file) do
        ".exs" -> elixir_sets(File.read!(file), relative)
        ".config" -> erlang_sets(file, relative)
      end
    end)
    |> Enum.uniq()
  end

  @doc """
  The keys the applications in `ebins` read at compile time
  (`Application.compile_env/3`): the application and the first key of
  each path, from the `compile_env` Mix writes in the `.app` file.
  """
  @spec compile_env([Path.t()]) :: [{atom(), atom()}]
  def compile_env(ebins) do
    for ebin <- ebins,
        app_file <- Path.wildcard(Path.join(ebin, "*.app")),
        {:ok, [{:application, _app, spec}]} <- [:file.consult(app_file)],
        {app, [key | _path], _value} <- Keyword.get(spec, :compile_env, []),
        is_atom(key),
        uniq: true,
        do: {app, key}
  end

  # ── Mix's config files ────────────────────────────────────────────────

  defp elixir_sets(text, file) do
    case Code.string_to_quoted(text, columns: false) do
      {:ok, ast} ->
        {_ast, sets} = Macro.prewalk(ast, [], &config_call(&1, &2, file))
        sets

      {:error, _reason} ->
        []
    end
  end

  defp config_call({:config, meta, [app, opts]} = node, sets, file)
       when is_atom(app) and is_list(opts) do
    keys = for {key, _value} <- opts, is_atom(key), do: {app, key, file, meta[:line]}
    {node, keys ++ sets}
  end

  defp config_call({:config, meta, [app, key, _value]} = node, sets, file) when is_atom(app) do
    case config_key(key) do
      {:ok, key} -> {node, [{app, key, file, meta[:line]} | sets]}
      :error -> {node, sets}
    end
  end

  defp config_call(node, sets, _file), do: {node, sets}

  defp config_key(key) when is_atom(key), do: {:ok, key}

  defp config_key({:__aliases__, _meta, parts}) do
    if Enum.all?(parts, &is_atom/1), do: {:ok, Module.concat(parts)}, else: :error
  end

  defp config_key(_key), do: :error

  # ── Erlang config files ───────────────────────────────────────────────

  defp erlang_sets(path, file) do
    with {:ok, [apps]} when is_list(apps) <- :file.consult(path) do
      lines = path |> File.read!() |> String.split("\n")

      for {app, env} when is_atom(app) and is_list(env) <- apps,
          {key, _value} when is_atom(key) <- env,
          do: {app, key, file, line(lines, key)}
    else
      _other -> []
    end
  end

  # The first line naming the key as a tuple's first element: the file's
  # terms carry no lines once consulted.
  defp line(lines, key) do
    pattern = ~r/\{\s*'?#{Regex.escape(Atom.to_string(key))}'?\s*,/

    case Enum.find_index(lines, &Regex.match?(pattern, &1)) do
      nil -> 1
      index -> index + 1
    end
  end
end
