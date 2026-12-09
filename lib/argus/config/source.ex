defmodule Argus.Config.Source do
  @moduledoc false

  # Where a project's argus configuration is read from, before
  # `Argus.Config.load/2` validates it.
  #
  #   * `mix/1` — `argus:` in a Mix project's `project/0`;
  #   * `rebar3/1` — `{argus, [...]}` in a `rebar.config`, read with
  #     `:file.consult/1`: the file is consulted, never evaluated (a
  #     `rebar.config.script` is not read). The rebar3 plugin's own keys
  #     live beside it under `{argus_plugin, [...]}`, which argus leaves
  #     to the plugin;
  #   * `file/1` — an `argus.config` of Erlang terms, for a Gleam or
  #     erlang.mk project or a directory of beams: a list of `{Key, Value}`
  #     tuples, or one such tuple per term.
  #
  # Each returns the raw configuration with its origin. A file that
  # cannot be read or parsed raises `Argus.ConfigError`.

  alias Argus.ConfigError

  @typedoc "A raw configuration and where it came from."
  @type t :: {keyword() | term(), Argus.Config.origin()}

  @doc """
  The current Mix project's `argus:` keyword (empty when it has none).
  `project` is its `project/0` keyword, the current project's by
  default.
  """
  @spec mix(keyword()) :: t()
  def mix(project \\ Mix.Project.config()) do
    {Keyword.get(project, :argus, []), {:mix, mix_exs()}}
  end

  defp mix_exs do
    case Mix.Project.project_file() do
      nil -> "mix.exs"
      path -> path
    end
  end

  @doc """
  `{argus, Config}` in the `rebar.config` at `path` (`[]` when it names
  none).
  """
  @spec rebar3(Path.t()) :: t()
  def rebar3(path) do
    terms = consult!(path)
    origin = {:rebar3, path}

    case List.keyfind(terms, :argus, 0) do
      {:argus, raw} -> {raw, origin}
      nil -> {[], origin}
    end
  end

  @doc """
  The `argus.config` at `path`: one list of `{Key, Value}` tuples, or
  one tuple per term.
  """
  @spec file(Path.t()) :: t()
  def file(path) do
    origin = {:file, path}

    case consult!(path) do
      [raw] when is_list(raw) -> {raw, origin}
      terms -> {terms, origin}
    end
  end

  @doc """
  The `argus:` keyword of the Mix project whose `mix.exs` is at `path`,
  read from its syntax: the file is parsed, never evaluated, so it can
  be read from outside the project. The keyword must be written out in
  `project/0` (literals, module names and `~r` regexes); one computed
  by a call raises `Argus.ConfigError`, which says to run from the
  project itself, where `mix/1` reads it as Mix does.
  """
  @spec mix_file(Path.t()) :: t()
  def mix_file(path) do
    origin = {:mix, path}

    with {:ok, text} <- File.read(path),
         {:ok, ast} <- Code.string_to_quoted(text, file: path) do
      {project_argus(ast, path), origin}
    else
      {:error, {meta, message, token}} ->
        raise ConfigError.unreadable(path, "line #{meta[:line]}: #{message}#{token}")

      {:error, reason} ->
        raise ConfigError.unreadable(path, :file.format_error(reason) |> IO.chardata_to_string())
    end
  end

  # `argus:` in the keyword `project/0` returns, as written.
  defp project_argus(ast, path) do
    {_, found} =
      Macro.prewalk(ast, nil, fn
        {:def, _, [{:project, _, args}, [do: body]]} = node, nil when args in [nil, []] ->
          {node, last_expr(body)}

        node, found ->
          {node, found}
      end)

    with keyword when is_list(keyword) <- found,
         {:ok, written} <- Keyword.fetch(keyword, :argus) do
      literal!(written, path)
    else
      _ -> []
    end
  end

  defp last_expr({:__block__, _, exprs}), do: List.last(exprs)
  defp last_expr(expr), do: expr

  defp literal!(list, path) when is_list(list), do: Enum.map(list, &literal!(&1, path))
  defp literal!({a, b}, path), do: {literal!(a, path), literal!(b, path)}

  defp literal!({:{}, _, elements}, path),
    do: List.to_tuple(Enum.map(elements, &literal!(&1, path)))

  defp literal!({:__aliases__, _, parts} = node, path) do
    if Enum.all?(parts, &is_atom/1), do: Module.concat(parts), else: computed!(node, path)
  end

  defp literal!({:sigil_r, _, [{:<<>>, _, [source]}, modifiers]}, _path) when is_binary(source),
    do: Regex.compile!(source, to_string(modifiers))

  defp literal!(value, _path)
       when is_atom(value) or is_binary(value) or is_number(value),
       do: value

  defp literal!(node, path), do: computed!(node, path)

  defp computed!(node, path) do
    raise ConfigError.unreadable(
            path,
            "argus: in project/0 computes #{Macro.to_string(node)}, which is read only by running " <>
              "from the project itself (`mix argus.design .` there)"
          )
  end

  @doc """
  The configuration of a project rooted at `root`, from its own source:
  `rebar.config` for rebar3, `argus.config` for the rest, `[]` when the
  file is not there. `config` (`--config`) names a file to read instead:
  a `rebar.config` is read as rebar3's, anything else as an
  `argus.config`.
  """
  @spec for_project(Path.t(), :rebar3 | atom(), Path.t() | nil) :: t()
  def for_project(root, kind, config \\ nil)

  def for_project(_root, _kind, config) when is_binary(config) do
    if Path.basename(config) == "rebar.config", do: rebar3(config), else: file(config)
  end

  def for_project(root, :rebar3, nil) do
    path = Path.join(root, "rebar.config")
    if File.regular?(path), do: rebar3(path), else: {[], {:rebar3, path}}
  end

  def for_project(root, _kind, nil) do
    path = Path.join(root, "argus.config")
    if File.regular?(path), do: file(path), else: {[], {:file, path}}
  end

  defp consult!(path) do
    case :file.consult(String.to_charlist(path)) do
      {:ok, terms} ->
        terms

      {:error, {line, module, reason}} ->
        raise ConfigError.unreadable(
                path,
                "line #{line}: #{module.format_error(reason) |> IO.chardata_to_string()}"
              )

      {:error, reason} ->
        raise ConfigError.unreadable(path, :file.format_error(reason) |> IO.chardata_to_string())
    end
  end
end
