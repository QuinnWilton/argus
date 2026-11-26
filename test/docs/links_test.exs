defmodule Argus.Docs.LinksTest do
  @moduledoc """
  What the documents name is there: every file a document links or
  names by its path, every module and function it names in code, and
  every Mix task it tells a reader to run.

  A document that names a module since deleted, a function of another
  arity or a file since moved fails here, so a rename is finished in
  the documents by the change that makes it. The changelog is left out:
  it names what a release had, which later ones may not.
  """

  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)

  @documents ["AGENTS.md", "README.md", "CONTRIBUTING.md"] ++
               (Path.wildcard(Path.join(@root, "docs/**/*.md"))
                |> Enum.map(&Path.relative_to(&1, @root)))

  for document <- @documents, do: @external_resource(Path.join(@root, document))

  # A name a document gives as an example of what a reader would write,
  # which no code here defines.
  @examples ~r/^(MyApp|MyPkg|Stockroom|Chrono|Kiosk|Lobby|Till|Demo|Mod|Some|Graph|Reach)\b/

  defp text(document), do: File.read!(Path.join(@root, document))

  # A document's text outside its fenced blocks: a block is code, held
  # by the tests that run it, or another tool's.
  defp prose(document) do
    document
    |> text()
    |> String.split("\n")
    |> Enum.reduce({[], false}, fn line, {kept, fenced?} ->
      cond do
        line =~ ~r/^\s*```/ -> {kept, not fenced?}
        fenced? -> {kept, true}
        true -> {[line | kept], false}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
    |> Enum.join("\n")
  end

  defp code_spans(document) do
    for [_, span] <- Regex.scan(~r/`([^`\n]+)`/, prose(document)), do: span
  end

  defp missing(document, found), do: {document, Enum.uniq(found)}

  defp assert_none(missing, what) do
    missing = Enum.reject(missing, fn {_document, found} -> found == [] end)

    assert missing == [],
           Enum.map_join(missing, "\n", fn {document, found} ->
             "#{document} names #{what}: #{Enum.join(found, ", ")}"
           end)
  end

  test "every file a document links is there" do
    for document <- @documents do
      dir = Path.dirname(Path.join(@root, document))

      found =
        for [_, target] <- Regex.scan(~r/\]\(([^)#\s]+)(?:#[^)]*)?\)/, prose(document)),
            not String.contains?(target, "://"),
            not File.exists?(Path.expand(target, dir)),
            do: target

      missing(document, found)
    end
    |> assert_none("a file that is not there")
  end

  test "every path a document names in code is there" do
    for document <- @documents do
      found =
        for span <- code_spans(document),
            [path] <-
              Regex.scan(~r/^(?:lib|test|docs|native|bin|examples|integrations)\/[^\s:]+/, span),
            path = String.trim_trailing(path, ","),
            # A placeholder (`test/kinds/NAME_test.exs`) names no file.
            not (path =~ ~r/[A-Z]{3,}|<|\.\.\./),
            not path_there?(path),
            do: path

      missing(document, found)
    end
    |> assert_none("a path that is not there")
  end

  # A path may be a pattern (`lib/argus/rules/{base,layer2}.ex`); one
  # that is no pattern the file system reads is looked for as written.
  defp path_there?(path) do
    Path.wildcard(Path.join(@root, path)) != []
  rescue
    ErlangError -> File.exists?(Path.join(@root, path))
  end

  # `Module`, `Module.fun/arity`, `c:Module.callback/arity`, `t:Module.type/arity`.
  @named ~r/^(?<kind>[ct]:)?(?<module>(?:Argus|Herbrand|Mix\.Tasks)(?:\.[A-Z][A-Za-z0-9]*)*)(?:\.(?<fun>[a-z_][A-Za-z0-9_]*[?!]?)\/(?<arity>\d+))?$/

  defp there?(%{"module" => module, "kind" => kind, "fun" => fun, "arity" => arity}) do
    module = Module.concat([module])

    cond do
      not Code.ensure_loaded?(module) ->
        fun == "" and (namespace?(module) or test_module?(module))

      fun == "" ->
        true

      kind == "c:" ->
        {String.to_atom(fun), String.to_integer(arity)} in module.behaviour_info(:callbacks)

      kind == "t:" ->
        {:ok, types} = Code.Typespec.fetch_types(module)

        Enum.any?(types, fn {_kind, {name, _definition, args}} ->
          name == String.to_atom(fun) and length(args) == String.to_integer(arity)
        end)

      true ->
        name = String.to_atom(fun)
        arity = String.to_integer(arity)
        function_exported?(module, name, arity) or macro_exported?(module, name, arity)
    end
  end

  # A name that is no module and that modules are under
  # (`Argus.Rules.Clientlib`).
  defp namespace?(module) do
    {:ok, modules} = :application.get_key(:argus_beam, :modules)
    prefix = Atom.to_string(module) <> "."
    Enum.any?(modules, &String.starts_with?(Atom.to_string(&1), prefix))
  end

  # A test's module, which is compiled as its file runs and not before.
  defp test_module?(module) do
    defined = "defmodule #{inspect(module)} do"

    Path.join(@root, "test/**/*_test.exs")
    |> Path.wildcard()
    |> Enum.any?(&(File.read!(&1) =~ defined))
  end

  test "every module and function a document names in code is there" do
    for document <- @documents do
      found =
        for span <- code_spans(document),
            named = Regex.named_captures(@named, span),
            named != nil,
            not (named["module"] =~ @examples),
            not there?(named),
            do: span

      missing(document, found)
    end
    |> assert_none("what the code does not have")
  end

  test "every Mix task a document names is one" do
    for document <- @documents do
      found =
        for span <- code_spans(document),
            [_, task] <- Regex.scan(~r/^mix ((?:argus|herbrand)(?:\.[a-z_.]+)?)\b/, span),
            Mix.Task.get(task) == nil,
            do: task

      missing(document, found)
    end
    |> assert_none("a Mix task that is not one")
  end

  test "every diagnostic code a document names is Herbrand's, or one of argus's lints" do
    held = MapSet.new(Herbrand.Diagnostic.Codes.all(), & &1.code)

    for document <- @documents do
      found =
        for [code] <- Regex.scan(~r/\bH\d{3,4}\b/, text(document)), code not in held, do: code

      missing(document, found)
    end
    |> assert_none("a code the table does not hold")
  end
end
