defmodule Argus.Test.Metamorphic.Relations do
  @moduledoc """
  The metamorphic relations held over the kinds fixtures: each a way of
  rewriting the fixtures' program, and how its report is read back so
  that it compares with the report of the program as written
  (`Argus.Test.Metamorphic`).

  A relation `:holds` when argus is meant to report the rewritten
  program as it reports the original, and it does over every fixture:
  an exception to one, if it ever has any, is a fault to fix. A
  relation held by `:design` changes the code's shape, or what the
  program is beside, in a way an analysis may or may not see through.
  Its exceptions say which fixture modules' verdicts depend on that,
  and why.

  A relation compares by function (`t:Argus.Test.Metamorphic.place/0`)
  unless its rewriting moves code from one function to another, when
  it compares by module.
  """

  alias Argus.Test.Metamorphic
  alias Argus.Test.Metamorphic.Program
  alias Argus.Test.Morph

  @typedoc """
  A relation: its name, what it says, and how its two reports are
  compared. One that is `tagged` runs only when its tag is asked for.
  """
  @type t :: %{
          required(:name) => atom(),
          required(:says) => String.t(),
          required(:expect) => :holds | :design,
          required(:by) => :function | :module,
          optional(:tagged) => atom()
        }

  @relations [
    %{
      name: :rename,
      says:
        "naming every family another way, so that the modules sort in another order, " <>
          "moves no finding but by the renaming",
      expect: :holds,
      by: :function
    },
    %{
      name: :reorder,
      says: "writing a module's functions in the reverse order moves no finding",
      expect: :holds,
      by: :function
    },
    %{
      name: :dead_code,
      says: "adding functions nothing calls moves no finding of the functions there were",
      expect: :holds,
      by: :function
    },
    %{
      name: :no_debug_info,
      says: "compiling without debug information moves no finding",
      expect: :holds,
      by: :function
    },
    %{
      name: :flip_params,
      says: "swapping the two parameters of each private helper moves no finding",
      expect: :holds,
      by: :function
    },
    %{
      name: :rename_private,
      says: "naming each private function another way moves no finding but by the renaming",
      expect: :holds,
      by: :function
    },
    %{
      name: :inline,
      says: "letting the Erlang compiler inline small helpers changes no module's verdict",
      expect: :design,
      by: :module
    },
    %{
      name: :extract_calls,
      says: "moving each call of another module into a helper changes no module's verdict",
      expect: :design,
      by: :module
    },
    %{
      name: :duplicate,
      says:
        "a program beside a copy of itself under other module names is reported " <>
          "as the two would be apart",
      expect: :design,
      by: :function
    },
    %{
      name: :toolchain,
      says: "compiling the fixtures with the other supported Erlang and Elixir moves no finding",
      expect: :holds,
      by: :function,
      # Asked for by name (`mix test --only toolchains`): it needs the
      # other toolchain installed.
      tagged: :toolchains
    },
    %{
      name: :add_modules,
      says: "adding modules that call nothing of the program loses and adds no finding in it",
      expect: :holds,
      by: :function
    }
  ]

  @doc "Every relation, in the order a reader meets them."
  @spec all() :: [t()]
  def all, do: @relations

  @doc "The relation named `name`."
  @spec fetch!(atom()) :: t()
  def fetch!(name), do: Enum.find(@relations, &(&1.name == name)) || raise(KeyError, key: name)

  @typedoc "A program as written and what argus reports of it, whole and by place."
  @type solved :: %{
          program: Program.t(),
          findings: [Argus.Findings.finding()],
          places: MapSet.t(Metamorphic.place())
        }

  @doc """
  The kinds fixtures as they are written, built and solved once for
  the run (`base/3`), by whichever relation asks first.
  """
  @spec fixtures() :: solved()
  def fixtures do
    Metamorphic.once(:fixtures, fn ->
      base(Metamorphic.families(), "Base", Metamorphic.suite_dir!("argus_morph_base"))
    end)
  end

  @doc """
  Holds the relation `name` over the kinds fixtures, but for the
  modules `exceptions` lists for it, each of which must still differ
  (`Argus.Test.Metamorphic.check!/1`).
  """
  @spec check!(atom(), [Metamorphic.exception()]) :: :ok
  def check!(name, exceptions) do
    relation = fetch!(name)
    base = fixtures()
    dir = Argus.Test.Files.tmp_dir!("argus_morph_#{name}")
    label = Macro.camelize(Atom.to_string(name))
    observed = observe(name, Metamorphic.families(), label, dir, base.program)

    # A renaming of the families renames them in the compiler's words
    # too, and another compiler warns of what it will.
    if name not in [:rename, :toolchain],
      do: Metamorphic.same_warnings!(base.program, observed.program)

    Metamorphic.check!(%{
      relation: name,
      differences:
        differences(
          relation,
          held(name, expected(name, base.places)),
          held(name, observed.places)
        ),
      exceptions: exceptions,
      sources: observed.sources,
      root: observed.root
    })
  end

  # The generated family (`Argus.Test.Scenarios.family/0`) is not held
  # to stand beside a copy of itself: every class that names a table,
  # a process or a supervisor then has a rival of the same name, by
  # design.
  defp held(:duplicate, places) do
    places
    |> Enum.reject(fn place -> String.starts_with?(elem(place, 2), "Scenario.") end)
    |> MapSet.new()
  end

  defp held(_name, places), do: places

  defp differences(%{by: :function}, expected, got), do: Metamorphic.differences(expected, got)

  defp differences(%{by: :module}, expected, got),
    do: Metamorphic.differences(Metamorphic.by_module(expected), Metamorphic.by_module(got))

  # ── Chains of the rewritings that hold ─────────────────────────────

  @typedoc """
  One rewriting of a chain: a relation that holds and only rewrites,
  or the functions shuffled by a seed.
  """
  @type step ::
          :rename
          | :reorder
          | {:shuffle, non_neg_integer()}
          | :dead_code
          | :no_debug_info
          | :flip_params
          | :rename_private

  @typedoc "What one run of the chain property is: a family, and the rewritings applied in order."
  @type knobs :: %{family: Metamorphic.family(), chain: [step()]}

  @doc """
  Knobs for `check_knobs!/1`: any one family under a short chain of
  the rewritings that hold alone. A failure shrinks toward a shorter
  chain and the plainest rewriting.
  """
  @spec knobs() :: StreamData.t(knobs())
  def knobs do
    families = for {family, _source} <- Metamorphic.families(), do: family

    step =
      StreamData.one_of([
        StreamData.member_of([
          :reorder,
          :dead_code,
          :no_debug_info,
          :flip_params,
          :rename_private,
          :rename
        ]),
        StreamData.map(StreamData.integer(0..999), &{:shuffle, &1})
      ])

    StreamData.fixed_map(%{
      family: StreamData.member_of(families),
      chain: StreamData.uniq_list_of(step, min_length: 1, max_length: 3)
    })
  end

  @doc """
  Holds that one family, rewritten by each step of a chain in order,
  is reported as the family is alone. The knobs are in the failure's
  message: listed in the regressions file, they are checked first by
  every later run.

  A chain is of rewritings that hold alone. Of a module that
  `exceptions` list one of its rewritings as not holding of, it claims
  nothing: the module is left out, and the rewriting's own test holds
  that it still differs.
  """
  @spec check_knobs!(knobs(), [Metamorphic.exception()]) :: :ok
  def check_knobs!(%{family: family, chain: chain} = knobs, exceptions \\ []) do
    source = source!(family)
    alone = alone(family)
    tag = Macro.camelize(family)

    dir = Argus.Test.Files.tmp_dir!("argus_morph_chain")
    label = "Chain#{System.unique_integer([:positive])}" <> tag
    root = "Argus.Morph." <> label

    program =
      Metamorphic.build([{family, source}], label, dir, fn _family, source ->
        Enum.reduce(chain, source, &step(&1, &2, root))
      end)

    if :rename not in chain, do: Metamorphic.same_warnings!(alone.program, program)

    places = Enum.reduce(chain, places(program), &read_back/2)

    excepted =
      for %{relation: relation, module: module} <- exceptions,
          relation in chain,
          into: MapSet.new(),
          do: module

    differences =
      alone.places
      |> Metamorphic.differences(places)
      |> Map.reject(fn {module, _moved} -> MapSet.member?(excepted, module) end)

    Metamorphic.check!(%{
      relation: :chain,
      differences: differences,
      exceptions: [],
      sources: program.sources,
      root: root,
      knobs: knobs
    })
  end

  @doc """
  One family as it is written, built and solved alone, once for the
  run by whichever caller asks first.
  """
  @spec alone(Metamorphic.family()) :: solved()
  def alone(family) do
    Metamorphic.once({:alone, family}, fn ->
      base(
        [{family, source!(family)}],
        "Alone" <> Macro.camelize(family),
        Metamorphic.suite_dir!("argus_morph_alone")
      )
    end)
  end

  defp source!(family) do
    Enum.find_value(Metamorphic.families(), fn {name, source} -> name == family && source end) ||
      raise ArgumentError, "no kinds fixture family is named #{inspect(family)}"
  end

  defp step(:rename, source, root), do: rename_families(source, root)
  defp step({:shuffle, seed}, source, _root), do: Morph.reorder(source, {:shuffle, seed})
  defp step(name, source, _root), do: morph(name).(source)

  # A rewritten program's places as the program as written names them.
  # Every step's reading is applied whatever the order the steps were
  # taken in: no two of them read the same part of a place.
  defp read_back(:rename, places) do
    MapSet.new(places, fn {analysis, kind, module, function, arity} ->
      {analysis, kind, original_family(module), function, arity}
    end)
  end

  defp read_back(:rename_private, places), do: unprefixed(places)

  # The added private function is renamed with the others when the
  # renaming comes after it.
  defp read_back(:dead_code, places) do
    dead = Morph.dead_functions()

    places
    |> unprefixed()
    |> MapSet.reject(fn {_analysis, _kind, _module, function, _arity} -> function in dead end)
  end

  defp read_back(_step, places), do: places

  defp unprefixed(places) do
    prefix = Morph.private_prefix()

    MapSet.new(places, fn {analysis, kind, module, function, arity} ->
      name = function |> Atom.to_string() |> String.replace_prefix(prefix, "")
      {analysis, kind, module, String.to_atom(name), arity}
    end)
  end

  @typedoc """
  A report read back: its places as the base program names them, the
  rewritten program, and its sources and root to show.
  """
  @type observed :: %{
          places: MapSet.t(Metamorphic.place()),
          sources: %{Metamorphic.family() => String.t()},
          root: String.t(),
          program: Program.t()
        }

  @doc """
  The fixtures as they are written, compiled under a root of their own
  and solved: what every relation compares against. `label` names the
  program; `dir` holds its beams.
  """
  @spec base([{Metamorphic.family(), String.t()}], String.t(), Path.t()) :: solved()
  def base(families, label, dir) do
    program = Metamorphic.build(families, label, dir)
    findings = Metamorphic.findings(program)
    %{program: program, findings: findings, places: Metamorphic.places(findings, program.root)}
  end

  @doc """
  Rewrites `families` as the relation `name` does, solves the result,
  and reads its places back as the program as written names them.
  `label` names the rewritten program, and `base` is the program as
  written, for the relations that solve the two together.
  """
  @spec observe(atom(), [{Metamorphic.family(), String.t()}], String.t(), Path.t(), Program.t()) ::
          observed()
  def observe(name, families, label, dir, base)

  def observe(:rename, families, label, dir, _base) do
    root = "Argus.Morph." <> label

    program =
      Metamorphic.build(families, label, dir, fn _family, source ->
        rename_families(source, root)
      end)

    observed(program, read_back(:rename, places(program)))
  end

  def observe(:duplicate, families, label, dir, base) do
    copy = Metamorphic.build(families, label, dir)
    findings = Metamorphic.findings(base.beams ++ copy.beams)

    # Each copy is read back on its own; a place only one of them holds
    # is told apart by saying which.
    places =
      for {program, tag} <- [{base, ""}, {copy, "the copy's "}],
          {analysis, kind, module, function, arity} <-
            findings |> in_program(program) |> Metamorphic.places(program.root),
          into: MapSet.new(),
          do: {analysis, tag <> kind, module, function, arity}

    observed(copy, places)
  end

  def observe(:add_modules, _families, label, dir, base) do
    added = Metamorphic.build([{"bystanders", bystanders()}], label, dir)
    findings = Metamorphic.findings(base.beams ++ added.beams)
    observed(base, findings |> in_program(base) |> Metamorphic.places(base.root))
  end

  def observe(:toolchain, families, label, dir, _base) do
    program = Metamorphic.build_with(other_toolchain(), families, label, dir)
    observed(program, places(program))
  end

  # A finding at the code `dead_code` adds is argus's to make: the
  # relation is about the functions there were (`read_back/2`).
  def observe(name, families, label, dir, _base)
      when name in [
             :reorder,
             :dead_code,
             :no_debug_info,
             :flip_params,
             :rename_private,
             :inline,
             :extract_calls
           ] do
    program = rewritten(families, label, dir, morph(name))
    observed(program, read_back(name, places(program)))
  end

  @doc """
  What the program as written is expected to report under the relation
  `name`, given what it reports alone: the same, but for a program
  solved beside its copy, which reports each place twice.
  """
  @spec expected(atom(), MapSet.t(Metamorphic.place())) :: MapSet.t(Metamorphic.place())
  def expected(:duplicate, places) do
    for {analysis, kind, module, function, arity} <- places,
        tag <- ["", "the copy's "],
        into: MapSet.new(),
        do: {analysis, tag <> kind, module, function, arity}
  end

  def expected(_name, places), do: places

  @doc """
  The rewriting of a source a relation performs, for a relation that
  only rewrites (`reorder`, `dead_code`, `no_debug_info`, `flip_params`,
  `rename_private`, `inline`, `extract_calls`).
  """
  @spec morph(atom()) :: (String.t() -> String.t())
  def morph(:reorder), do: &Morph.reorder/1
  def morph(:dead_code), do: &Morph.dead_code/1
  def morph(:no_debug_info), do: &Morph.no_debug_info/1
  def morph(:flip_params), do: &Morph.flip_params/1
  def morph(:rename_private), do: &Morph.rename_private/1
  def morph(:inline), do: &Morph.inline/1
  def morph(:extract_calls), do: &Morph.extract_calls/1

  defp rewritten(families, label, dir, morph),
    do: Metamorphic.build(families, label, dir, fn _family, source -> morph.(source) end)

  defp places(program), do: program |> Metamorphic.findings() |> Metamorphic.places(program.root)

  defp observed(program, places),
    do: %{places: places, sources: program.sources, root: program.root, program: program}

  # The findings in the modules of one program of several solved together.
  defp in_program(findings, %Program{root: root}) do
    Enum.filter(findings, fn
      %{mfa: {module, _function, _arity}} ->
        String.contains?(inspect(module), root <> ".")

      # A finding of a module and no function of it is that module's.
      %{mfa: nil, module: module} when module != nil ->
        String.contains?(inspect(module), root <> ".")

      _of_no_module ->
        false
    end)
  end

  # ── The other toolchain ────────────────────────────────────────────

  # The two toolchains argus supports, as asdf names them: the floor and
  # the one new work is done on.
  @toolchains [
    %{erlang: "28.3", elixir: "1.19.4-otp-28"},
    %{erlang: "29.1.1", elixir: "1.20.4-otp-29"}
  ]

  @doc """
  The supported toolchain the suite is not running on: the floor
  (Erlang/OTP 28.3 with Elixir 1.19.4) when it runs on the default, the
  default (29.1.1 with 1.20.4) when it runs on the floor. Told apart by
  the running Elixir's version. The relation is meant to be run from
  the default toolchain: the floor's runtime is not promised to read
  what a later compiler writes.
  """
  @spec other_toolchain() :: Metamorphic.toolchain()
  def other_toolchain do
    running = System.version()

    Enum.find(@toolchains, fn %{elixir: elixir} ->
      not String.starts_with?(elixir, running <> "-")
    end)
  end

  # ── Families under other names ─────────────────────────────────────

  # A family's name spelled backwards behind a letter: another name that
  # sorts elsewhere, and that `original_family/1` reads back.
  defp rename_families(source, root) do
    Regex.replace(~r/#{Regex.escape(root)}\.([A-Z][A-Za-z0-9]*)/, source, fn _all, family ->
      root <> ".R" <> String.reverse(family)
    end)
  end

  defp original_family(module) do
    case String.split(module, ".") do
      ["Mix", "R" <> reversed | rest] -> Enum.join(["Mix", String.reverse(reversed) | rest], ".")
      ["R" <> reversed | rest] -> Enum.join([String.reverse(reversed) | rest], ".")
    end
  end

  # ── Modules that call nothing of the program ───────────────────────

  @doc """
  The source of what a program may find itself beside: servers that
  take any request, a process that registers a name it is handed, a
  module that writes tables it is handed. None names a fixture, so each
  stands for the code out of view that a closed-world premise ("no
  one else has a clause for this request", "no one else writes this
  table") is a premise about.
  """
  @spec bystanders() :: String.t()
  def bystanders do
    ~S'''
    defmodule Argus.Test.Fixtures.Kinds.Bystanders do
      defmodule Server do
        use GenServer

        def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

        @impl true
        def init(arg), do: {:ok, arg}

        @impl true
        def handle_call(request, _from, state), do: {:reply, {:seen, request}, state}

        @impl true
        def handle_cast(_request, state), do: {:noreply, state}

        @impl true
        def handle_info(_message, state), do: {:noreply, state}
      end

      defmodule Machine do
        @behaviour :gen_statem

        def start_link(arg), do: :gen_statem.start_link(__MODULE__, arg, [])

        @impl true
        def callback_mode, do: :handle_event_function

        @impl true
        def init(arg), do: {:ok, :idle, arg}

        @impl true
        def handle_event({:call, from}, request, _state, _data),
          do: {:keep_state_and_data, [{:reply, from, {:seen, request}}]}

        def handle_event(_type, _content, _state, _data), do: :keep_state_and_data
      end

      defmodule Names do
        def claim(name, pid), do: Process.register(pid, name)
        def find(name), do: Process.whereis(name)
        def release(name), do: Process.unregister(name)
      end

      defmodule Rows do
        def put(table, key, value), do: :ets.insert(table, {key, value})
        def get(table, key), do: :ets.lookup(table, key)
        def drop(table, key), do: :ets.delete(table, key)
      end

      defmodule Sup do
        use Supervisor

        def start_link(arg), do: Supervisor.start_link(__MODULE__, arg)

        @impl true
        def init(_arg) do
          Supervisor.init([{Argus.Test.Fixtures.Kinds.Bystanders.Server, []}],
            strategy: :one_for_one
          )
        end
      end
    end
    '''
  end
end
