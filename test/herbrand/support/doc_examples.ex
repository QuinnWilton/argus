defmodule Herbrand.Test.DocExamples do
  @moduledoc """
  The code a guide shows, run: what holds a document's examples to the
  library.

  A guide is Markdown, and every fenced block of it that says `elixir`
  is code a reader may copy. Each is one of two things:

    * a block with an `iex>` prompt is a doctest, and the test module
      runs it with `ExUnit.DocTest.doctest_file/2`;
    * any other block is compiled whole as the test module compiles
      (`compile!/2`), in the order the guide shows them, so the modules
      it defines are there for the doctests, and a block that does not
      compile fails the build of the test.

  A block in another language (`sh`, `text`) is not code of the
  library's and is not run. A fence that names no language is refused:
  an example nobody decided about would be one nothing holds.
  """

  @typedoc "A fenced block: the line its fence opens on, its language, and its text."
  @type block :: %{line: pos_integer(), language: String.t(), code: String.t()}

  @doc "The fenced blocks of the Markdown file at `path`, in order."
  @spec blocks(Path.t()) :: [block()]
  def blocks(path) do
    path
    |> File.read!()
    |> String.split("\n")
    |> Enum.with_index(1)
    |> collect(nil, [])
  end

  defp collect([], nil, blocks), do: Enum.reverse(blocks)

  defp collect([], %{line: line}, _blocks),
    do: raise(ArgumentError, "the fence opened at line #{line} is never closed")

  defp collect([{text, line} | rest], nil, blocks) do
    case Regex.run(~r/^\s*```(.*)$/, text) do
      [_, language] ->
        collect(rest, %{line: line, language: String.trim(language), lines: []}, blocks)

      nil ->
        collect(rest, nil, blocks)
    end
  end

  defp collect([{text, _line} | rest], %{lines: lines} = open, blocks) do
    if text =~ ~r/^\s*```\s*$/ do
      block = %{
        line: open.line,
        language: open.language,
        code: lines |> Enum.reverse() |> Enum.join("\n")
      }

      collect(rest, nil, [block | blocks])
    else
      collect(rest, %{open | lines: [text | lines]}, blocks)
    end
  end

  @doc """
  Evaluates every `elixir` block of the guide at `path` that is no
  doctest, in order, each at its own line of the guide, so a failure
  names the place a reader would look. Answers the modules they define.

  With `beams: dir`, each module a block defines is also written to
  `dir` as a BEAM file, in place of whatever `dir` held, and loaded
  from there: a module a
  reader's project compiles has a file, and a guide whose examples read
  a module's compiled code (a tool that analyzes BEAM files) needs its
  examples' modules to have one too.

  With `only: :modules`, a block that defines no module is left alone:
  for a document that shows fragments of rules beside whole modules,
  where only a whole module can be compiled.

  Raises `ArgumentError` for a fence with no language.
  """
  @spec compile!(Path.t(), beams: Path.t(), only: :modules) :: [module()]
  def compile!(path, opts \\ []) do
    blocks = blocks(path)

    for %{language: "", line: line} <- blocks do
      raise ArgumentError,
            "#{path}:#{line}: a fenced block names no language; say `elixir` for code " <>
              "that runs, or `sh` or `text` for what is not the library's"
    end

    beams = Keyword.get(opts, :beams)

    # What an earlier run wrote there is removed before anything is on
    # the code path: a module found there would be loaded, and compiling
    # it again would be a redefinition.
    if beams do
      File.rm_rf!(beams)
      File.mkdir_p!(beams)
    end

    whole? = Keyword.get(opts, :only) != :modules

    run =
      for %{language: "elixir", code: code} = block <- blocks,
          not doctest?(code),
          whole? or code =~ ~r/^defmodule /m,
          do: block

    Enum.flat_map(run, fn %{code: code, line: line} ->
      # The code starts on the line after its fence: blank lines before
      # it give the compiler the guide's own line numbers.
      modules = Code.compile_string(String.duplicate("\n", line) <> code, path)

      # Loaded again from its file, so that the VM answers where the
      # module's code is as it does of a project's own.
      for {module, binary} <- modules, beams != nil do
        file = Path.join(beams, "#{module}.beam")
        File.write!(file, binary)
        :code.purge(module)
        :code.delete(module)
        {:module, ^module} = :code.load_abs(String.to_charlist(Path.rootname(file)))
      end

      Enum.map(modules, &elem(&1, 0))
    end)
  after
    if dir = Keyword.get(opts, :beams), do: Code.prepend_path(dir)
  end

  @doc "Whether a block is a doctest: one of its lines opens with an `iex>` prompt."
  @spec doctest?(String.t()) :: boolean()
  def doctest?(code), do: code =~ ~r/^\s*iex(\(\d+\))?> /m
end
