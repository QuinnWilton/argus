defmodule Argus.Test.Metamorphic do
  @moduledoc """
  What a metamorphic test of the analyses is made of: the kinds
  fixtures' sources as a seed corpus, a program built from them under a
  transformation (`Argus.Test.Morph`), what argus reports of it, and
  the comparison of two reports.

  Such a test holds no expected finding. It says that a program and a
  rewriting of it are reported alike, by each finding's kind and place
  (`t:place/0`), wherever the rewriting does not change what the code
  does. A relation that is known not to hold of a fixture module, by
  design or by an imprecision, says so in a list of named exceptions
  (`t:exception/0`), and `check!/2` fails when a listed module stops
  differing, so the list only shrinks.

  ## Programs

  A program is never compiled under the fixtures' own names: the suite
  has those loaded, and other tests ask argus about them while this
  one runs. `build/3` names every module under a root of the program's
  own (`Argus.Morph.<label>`), compiles the sources in this VM and
  unloads the modules again; `t:place/0` names a module with the root
  left off, so two programs' reports compare.

  ## Stores

  No solve here keeps its facts in the suite's blob store: a rewritten
  program is new content each time, so nothing a run keeps would ever
  be read again, and it would only bring the store's next collection
  forward. They share a store made for the run and removed after it
  (`store/0`).
  """

  alias Argus.Test.Files
  alias Argus.Test.Morph

  @fixtures Path.expand("../fixtures/kinds", __DIR__)

  # The roots the kinds fixtures name their modules under, and what
  # each becomes under a program's root. A fixture of what `mix` tasks
  # do is named under `Mix`, which the tooling rules read.
  @roots [{"Argus.Test.Fixtures.Kinds", ""}, {"Mix.ArgusFixtures.Kinds", "Mix."}]

  @typedoc "A fixture family: its file's name without `_fixture.ex`."
  @type family :: String.t()

  @typedoc """
  Where a finding is and what it is: its analysis, its kind, its module
  as the fixtures name it under their root (`"FieldNamesake.Keeps"`),
  and its function (`:module` and `-1` for a finding of the module and
  no function of it).
  """
  @type place :: {atom(), Argus.Findings.kind(), String.t(), atom(), arity() | -1}

  @typedoc "The same without the function: for a rewriting that moves code between functions."
  @type module_place :: {atom(), Argus.Findings.kind(), String.t()}

  @typedoc """
  A fixture module a relation is known not to hold of, and why. The
  module is named as a `t:place/0` names it.
  """
  @type exception :: %{relation: atom(), module: String.t(), reason: String.t()}

  defmodule Program do
    @moduledoc "Fixture families compiled under a root of their own."

    @enforce_keys [:label, :root, :sources, :beams, :warnings]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            label: String.t(),
            root: String.t(),
            sources: %{Argus.Test.Metamorphic.family() => String.t()},
            beams: [Path.t()],
            warnings: %{Argus.Test.Metamorphic.family() => [String.t()]}
          }
  end

  @doc """
  The seed corpus: the kinds fixtures as they are written, each family
  and its source, and one family more that is generated, the plainest
  scenario of every class (`Argus.Test.Scenarios.family/0`).
  """
  @spec families() :: [{family(), String.t()}]
  def families do
    kinds =
      for path <- @fixtures |> Path.join("*_fixture.ex") |> Path.wildcard() |> Enum.sort() do
        {Path.basename(path, "_fixture.ex"), File.read!(path)}
      end

    kinds ++ [Argus.Test.Scenarios.family()]
  end

  @doc """
  A value made once for the whole run by whichever caller is first, the
  others waiting for it: what several test modules compare against (the
  fixtures' report as they are written).
  """
  @spec once(term(), (-> value)) :: value when value: term()
  def once(name, make) do
    key = {__MODULE__, name}

    :global.trans({key, self()}, fn ->
      case :persistent_term.get(key, :none) do
        :none ->
          made = make.()
          :persistent_term.put(key, made)
          made

        made ->
          made
      end
    end)
  end

  @doc "A scratch directory removed when the suite ends: for what `once/2` makes."
  @spec suite_dir!(String.t()) :: Path.t()
  def suite_dir!(prefix) do
    dir = Path.join(System.tmp_dir!(), "#{prefix}_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    ExUnit.after_suite(fn _result -> Files.rm_rf!(dir) end)
    dir
  end

  @doc """
  Compiles `families` under the root `Argus.Morph.<label>`, each source
  first passed to `morph` with its family, and writes the beams under
  `dir`. `label` is a module name's segment, and no two programs alive
  at once in a run share one.

  A source that does not compile once rewritten raises, showing the
  rewritten source: that is a fault of the transformation, not a
  finding that moved.
  """
  @spec build([{family(), String.t()}], String.t(), Path.t(), (family(), String.t() ->
                                                                 String.t())) :: Program.t()
  def build(families, label, dir, morph \\ fn _family, source -> source end) do
    root = "Argus.Morph." <> label
    out = Path.join(dir, label)
    File.mkdir_p!(out)

    # Each family is a file of its own that names no other's modules,
    # so they compile side by side.
    compiled =
      families
      |> Task.async_stream(
        fn {family, source} ->
          rewritten = morph.(family, rooted(source, root))
          {family, rewritten, compile(rewritten, family, label, out)}
        end,
        ordered: true,
        timeout: :infinity
      )
      |> Enum.map(fn
        {:ok, {family, rewritten, {:ok, beams, warnings}}} ->
          {family, rewritten, beams, warnings}

        {:ok, {_family, _rewritten, {:error, message}}} ->
          raise ExUnit.AssertionError, message: message
      end)

    %Program{
      label: label,
      root: root,
      sources: Map.new(compiled, fn {family, source, _, _} -> {family, source} end),
      beams: Enum.flat_map(compiled, &elem(&1, 2)),
      warnings: Map.new(compiled, fn {family, _, _, warnings} -> {family, warnings} end)
    }
  end

  @typedoc """
  A toolchain other than the one the suite runs on, as asdf names its
  two parts (`asdf list erlang`, `asdf list elixir`).
  """
  @type toolchain :: %{erlang: String.t(), elixir: String.t()}

  @doc """
  `build/3`, compiled by another toolchain's own `elixirc` and not in
  this VM: each family's source named under `Argus.Morph.<label>` is
  written to a file and compiled in one run of the compiler `asdf exec`
  starts for `toolchain`, the beams written under `dir`. The fixtures
  use nothing but Elixir's own modules, so they compile with no
  project around them.

  Raises with the compiler's output when it fails, and says how to
  install the toolchain when asdf has none of that name.
  """
  @spec build_with(toolchain(), [{family(), String.t()}], String.t(), Path.t()) :: Program.t()
  def build_with(%{erlang: erlang, elixir: elixir}, families, label, dir) do
    root = "Argus.Morph." <> label
    out = Path.join(dir, label)
    sources = Path.join(out, "src")
    File.mkdir_p!(sources)

    rewritten = for {family, source} <- families, do: {family, rooted(source, root)}

    files =
      for {family, source} <- rewritten do
        path = Path.join(sources, family <> ".ex")
        File.write!(path, source)
        path
      end

    # Through `asdf exec`, never the `elixirc` on the path: under a
    # Mix that asdf started, the path leads with the running
    # toolchain's own directories, and its compiler would answer.
    asdf =
      System.find_executable("asdf") ||
        raise "no asdf on the path: the other toolchain is run through it"

    # The running toolchain's own directories are taken off the path as
    # well, so that the `erl` the other Elixir starts is asdf's choice.
    path =
      System.get_env("PATH", "")
      |> String.split(":")
      |> Enum.reject(&String.contains?(&1, "/installs/"))
      |> Enum.join(":")

    env = [{"ASDF_ERLANG_VERSION", erlang}, {"ASDF_ELIXIR_VERSION", elixir}, {"PATH", path}]
    run = fn args -> System.cmd(asdf, ["exec" | args], env: env, stderr_to_stdout: true) end

    install =
      "If asdf has no such version: `asdf install erlang #{erlang}` and " <>
        "`asdf install elixir #{elixir}`."

    # The compiler that answers must be the one asked for, or the
    # comparison is of a toolchain with itself.
    probe =
      "IO.write(System.version() <> \" \" <> List.to_string(:erlang.system_info(:otp_release)))"

    wanted = (elixir |> String.split("-") |> hd()) <> " " <> (erlang |> String.split(".") |> hd())

    case run.(["elixir", "-e", probe]) do
      {^wanted, 0} ->
        :ok

      {answer, status} ->
        raise "asked asdf for Elixir and Erlang/OTP #{inspect(wanted)} and got " <>
                "#{inspect(answer)} (status #{status}). " <> install
    end

    {output, status} = run.(["elixirc", "--ignore-module-conflict", "-o", out | files])

    if status != 0 do
      raise "compiling the fixtures with Erlang #{erlang} and Elixir #{elixir} failed " <>
              "(status #{status}). " <> install <> "\n" <> output
    end

    %Program{
      label: label,
      root: root,
      sources: Map.new(rewritten),
      beams: Path.wildcard(Path.join(out, "*.beam")),
      warnings: %{}
    }
  end

  @doc "A fixture's source with its modules named under `root`."
  @spec rooted(String.t(), String.t()) :: String.t()
  def rooted(source, root) do
    Enum.reduce(@roots, source, fn {from, prefix}, source ->
      Morph.rename(source, from, prefix <> root)
    end)
  end

  @doc "The modules of a program, each as the fixtures name it (`local_name/2`)."
  @spec modules(Program.t()) :: MapSet.t(String.t())
  def modules(%Program{beams: beams, root: root}) do
    MapSet.new(beams, fn beam ->
      beam |> Path.basename(".beam") |> String.to_atom() |> local_name(root)
    end)
  end

  @doc """
  A module of a program as the fixtures name it: its root left off
  (`Argus.Morph.Base.FieldNamesake.Keeps` is `"FieldNamesake.Keeps"`).
  """
  @spec local_name(module(), String.t()) :: String.t()
  def local_name(module, root) do
    name = inspect(module)

    Enum.find_value(@roots, name, fn {_from, prefix} ->
      with true <- String.starts_with?(name, prefix),
           ["", local] <-
             name |> String.replace_prefix(prefix, "") |> String.split(root <> ".", parts: 2) do
        prefix <> local
      else
        _other -> nil
      end
    end)
  end

  # The beams of the modules `source` defines, written under `out`, and
  # what the compiler warned of. The modules are unloaded again: they
  # were loaded only because compiling loads them.
  defp compile(source, family, label, out) do
    # `mix test` loads its test files with no debug information, and
    # leaves the compiler that way: a program compiled here would have
    # none either, and argus reads who wrote a function from it (a
    # `use`d default callback, a macro's clause). The option is the
    # VM's; nothing in the suite asks for it to be off.
    Code.put_compiler_option(:debug_info, true)

    {result, diagnostics} =
      Code.with_diagnostics(fn ->
        try do
          {:ok, Code.compile_string(source, "#{label}/#{family}.ex")}
        rescue
          error -> {:error, error}
        end
      end)

    case result do
      {:ok, modules} ->
        beams =
          for {module, beam} <- modules do
            path = Path.join(out, "#{module}.beam")
            File.write!(path, beam)
            :code.purge(module)
            :code.delete(module)
            path
          end

        {:ok, beams, for(%{severity: :warning, message: message} <- diagnostics, do: message)}

      {:error, error} ->
        {:error,
         "the #{label} program's #{family} family does not compile, which is the " <>
           "transformation's fault, not argus's:\n" <>
           Exception.message(error) <>
           Enum.map_join(diagnostics, "", &("\n" <> &1.message)) <>
           "\n\n" <> source}
    end
  end

  @doc """
  Holds that compiling `rewritten` warned of nothing that compiling
  `original` did not, family by family, with each program's root read
  out of the messages. A rewriting that leaves a variable unused or a
  function unreachable has changed the program, and what argus then
  reports of it says nothing of argus.
  """
  @spec same_warnings!(Program.t(), Program.t()) :: :ok
  def same_warnings!(%Program{} = original, %Program{} = rewritten) do
    added =
      for {family, warnings} <- rewritten.warnings,
          before = for(w <- Map.get(original.warnings, family, []), do: unrooted(w, original)),
          new = for(w <- warnings, unrooted(w, rewritten) not in before, do: w),
          new != [],
          do: {family, new}

    if added != [] do
      raise ExUnit.AssertionError,
        message:
          "the #{rewritten.label} program compiles with warnings the program as written " <>
            "does not have, which is the transformation's fault, not argus's:\n" <>
            Enum.map_join(added, "\n", fn {family, new} ->
              "  #{family}: " <> Enum.join(new, "\n    ")
            end)
    end

    :ok
  end

  defp unrooted(message, %Program{root: root}), do: String.replace(message, root, "")

  @doc """
  What the built-in analyses report of `beams`, in the run's throwaway
  store (`store/0`). `opts` are `Argus.run_analyses/2`'s; a `:store`
  given is used instead and left as it is.
  """
  @spec findings([Path.t()] | Program.t(), keyword()) :: [Argus.Findings.finding()]
  def findings(beams, opts \\ [])
  def findings(%Program{beams: beams}, opts), do: findings(beams, opts)

  def findings(beams, opts) when is_list(beams),
    do: run(beams, Keyword.put_new_lazy(opts, :store, &store/0))

  @doc """
  Every fixture module the suite compiles (the fixtures of the analyses'
  tests, of the soundness tests and of the exclusions), with what the
  built-in analyses report of them all as one program: solved once for
  the run, by whichever test asks first.
  """
  @spec suite_fixtures() :: %{beams: [Path.t()], findings: [Argus.Findings.finding()]}
  def suite_fixtures do
    once(:suite_fixtures, fn ->
      prefixes = ["Elixir.Argus.Test.Fixtures.", "Elixir.Argus.Test.Soundness.", "Elixir.Excl."]

      beams =
        for beam <- Path.wildcard(Path.join(Mix.Project.compile_path(), "*.beam")),
            String.starts_with?(Path.basename(beam), prefixes),
            do: beam

      %{beams: beams, findings: findings(beams)}
    end)
  end

  @doc """
  The store this layer's solves keep their facts in: made for the run
  by the first solve and removed when the suite ends, never the
  suite's own. One for the run and not one a solve, because a store
  also keeps the programs the analyses are solved by, and a solve in
  an empty store spends most of its time making those again.
  """
  @spec store() :: Path.t()
  def store, do: once(:store, fn -> suite_dir!("argus_morph_store") end)

  @doc "A store of a solve's own, empty, removed when the calling test ends."
  @spec fresh_store!() :: Path.t()
  def fresh_store!, do: Files.tmp_dir!("argus_morph_fresh_store")

  defp run(beams, opts) do
    opts = Keyword.merge([analyses: :all, priors: :off], opts)

    case Argus.run_analyses(Enum.sort(beams), opts) do
      {:ok, %Argus.Findings{degraded: [], extraction_errors: [], findings: findings}} ->
        findings

      {:ok, %Argus.Findings{degraded: degraded, extraction_errors: errors}} ->
        raise "the run degraded: #{inspect(degraded)}; extraction errors: #{inspect(errors)}"

      {:error, reason} ->
        raise "argus failed: #{inspect(reason)}"
    end
  end

  @doc """
  The places of `findings` over a program rooted at `root`: every
  finding has one, so none can appear or vanish under a rewriting
  unseen. A finding of a module and no function of it (a supervisor
  listed as a worker, a wait argus places in no function) is at the
  function `:module`, which no program defines by that arity, and one
  of no module at all is at the module `"(none)"`.
  """
  @spec places([Argus.Findings.finding()], String.t()) :: MapSet.t(place())
  def places(findings, root) do
    MapSet.new(findings, fn
      %{analysis: analysis, kind: kind, mfa: {module, function, arity}} ->
        {analysis, kind, local_name(module, root), function, arity}

      %{analysis: analysis, kind: kind, mfa: nil, module: nil} ->
        {analysis, kind, "(none)", :module, -1}

      %{analysis: analysis, kind: kind, mfa: nil, module: module} ->
        {analysis, kind, local_name(module, root), :module, -1}
    end)
  end

  @doc "Places without their functions (`t:module_place/0`)."
  @spec by_module(MapSet.t(place())) :: MapSet.t(module_place())
  def by_module(places) do
    MapSet.new(places, fn {analysis, kind, module, _function, _arity} ->
      {analysis, kind, module}
    end)
  end

  @doc """
  The exceptions a file lists: the file is a list of maps, each a
  relation, a reason and the modules the reason holds of. One that
  names an Erlang/OTP release (`otp: "28"`) is an exception where the
  suite runs on that release and none elsewhere: the compiler of one
  release writes an instruction where another's writes a call.
  """
  @spec read_exceptions(Path.t()) :: [exception()]
  def read_exceptions(path) do
    {groups, _bindings} = Code.eval_file(path)

    for %{relation: relation, reason: reason, modules: modules} = group <- groups,
        Map.get(group, :otp, System.otp_release()) == System.otp_release(),
        module <- modules,
        do: %{relation: relation, module: module, reason: reason}
  end

  @doc "The knobs of earlier failures a file lists, oldest first."
  @spec read_regressions(Path.t()) :: [map()]
  def read_regressions(path) do
    {knobs, _bindings} = Code.eval_file(path)
    knobs
  end

  @doc """
  Adds `knobs` to the regressions a file lists, when they are not
  there: the file's comment is kept, and its list written again.
  """
  @spec record_regression(Path.t(), map()) :: :ok
  def record_regression(path, knobs) do
    listed = read_regressions(path)

    if knobs not in listed do
      comment =
        path
        |> File.read!()
        |> String.split("\n")
        |> Enum.take_while(&String.starts_with?(&1, "#"))

      body = inspect(listed ++ [knobs], pretty: true, limit: :infinity, width: 98)
      File.write!(path, Enum.join(comment, "\n") <> "\n" <> body <> "\n")
    end

    :ok
  end

  @typedoc "What two reports differ by, for each module that differs."
  @type differences :: %{String.t() => %{lost: [tuple()], gained: [tuple()]}}

  @doc """
  What `got` differs from `expected` by, for each module either names:
  the places only `expected` holds (`lost`) and only `got` holds
  (`gained`). Empty when the two are alike.
  """
  @spec differences(MapSet.t(tuple()), MapSet.t(tuple())) :: differences()
  def differences(expected, got) do
    lost = expected |> MapSet.difference(got) |> Enum.group_by(&elem(&1, 2))
    gained = got |> MapSet.difference(expected) |> Enum.group_by(&elem(&1, 2))

    for module <- Enum.uniq(Map.keys(lost) ++ Map.keys(gained)), into: %{} do
      {module,
       %{
         lost: lost |> Map.get(module, []) |> Enum.sort(),
         gained: gained |> Map.get(module, []) |> Enum.sort()
       }}
    end
  end

  @typedoc """
  What `check!/2` is told of a relation: its name, what differs, its
  exceptions (those of other relations are ignored), the modules the
  comparison covered (an exception outside them is not asked to fail),
  and the rewritten sources by family, to show.
  """
  @type checked :: %{
          required(:relation) => atom(),
          required(:differences) => differences(),
          required(:exceptions) => [exception()],
          required(:sources) => %{family() => String.t()},
          required(:root) => String.t(),
          optional(:covered) => MapSet.t(String.t()) | :all,
          optional(:knobs) => term()
        }

  @doc """
  Holds that a relation's differences are exactly its exceptions':
  a module that differs and is not listed fails, with what it lost and
  gained and its source as rewritten; a module that is listed and does
  not differ fails too, asking for the exception to be removed.
  """
  @spec check!(checked(), keyword()) :: :ok
  def check!(checked, _opts \\ []) do
    listed =
      for %{relation: relation, module: module} = exception <- checked.exceptions,
          relation == checked.relation,
          covered?(checked, module),
          into: %{},
          do: {module, exception}

    unexpected =
      for {module, moved} <- checked.differences,
          not Map.has_key?(listed, module),
          do: {module, moved}

    stale =
      for {module, exception} <- listed,
          not Map.has_key?(checked.differences, module),
          do: exception

    if unexpected != [] or stale != [] do
      raise ExUnit.AssertionError, message: message(checked, Enum.sort(unexpected), stale)
    end

    :ok
  end

  defp covered?(%{covered: %MapSet{} = covered}, module), do: MapSet.member?(covered, module)
  defp covered?(_checked, _module), do: true

  defp message(checked, unexpected, stale) do
    knobs =
      case checked do
        %{knobs: knobs} -> "\nreproduce with the knobs #{inspect(knobs, limit: :infinity)}\n"
        _ -> ""
      end

    moved =
      Enum.map_join(unexpected, "", fn {module, %{lost: lost, gained: gained}} ->
        "\n  #{module}\n" <>
          Enum.map_join(lost, "", &"    lost    #{show(&1)}\n") <>
          Enum.map_join(gained, "", &"    gained  #{show(&1)}\n")
      end)

    stale_text =
      Enum.map_join(stale, "", fn exception ->
        "\n  #{exception.module} no longer differs under #{checked.relation}: remove its " <>
          "exception (#{exception.reason})\n"
      end)

    sources =
      unexpected
      |> Enum.take(3)
      |> Enum.map_join("\n", fn {module, _} ->
        "\n── #{module}, as rewritten ──\n" <> source_of(checked, module)
      end)

    listing =
      if unexpected == [] do
        ""
      else
        "\nIf the difference is meant, list the modules as exceptions of " <>
          "#{inspect(checked.relation)}, with the reason:\n" <>
          Enum.map_join(unexpected, "", fn {module, _moved} -> "  #{inspect(module)},\n" end)
      end

    head =
      if unexpected == [],
        do: "the relation #{checked.relation} has exceptions that no longer fail",
        else:
          "the relation #{checked.relation} does not hold: argus reports the rewritten " <>
            "program differently from the program as written"

    head <> knobs <> moved <> stale_text <> listing <> sources
  end

  defp show({analysis, kind, _module, function, arity}),
    do: "#{analysis} #{kind} at #{function}/#{arity}"

  defp show({analysis, kind, _module}), do: "#{analysis} #{kind}"

  # A module's source in the rewritten program: its family's file is
  # the one that defines its outermost module.
  defp source_of(%{sources: sources, root: root}, module) do
    names = for {_from, prefix} <- @roots, do: unprefixed(module, prefix, root)

    Enum.find_value(sources, "(no source defines #{module})", fn {_family, source} ->
      Enum.find_value(names, fn name -> name && Morph.module_source(source, name) end)
    end)
  end

  # `local` as the program names it, when it is under `prefix`'s root.
  defp unprefixed(local, "", root), do: root <> "." <> local

  defp unprefixed(local, prefix, root) do
    if String.starts_with?(local, prefix),
      do: prefix <> root <> "." <> String.replace_prefix(local, prefix, "")
  end
end
