defmodule Argus.Design.Analysis do
  @moduledoc """
  The design review as an analysis the `:argus` compiler runs: the
  findings of `mix argus.design`, reported as argus's own are, and
  solved again only when what they read changes.

  argus's `:default` set brings it (`Argus.Analysis.Sets.modules/1`),
  so a project that names no analyses runs it. It is no built-in: it
  reads more than the beams. Its program's own inputs
  (`Argus.Design.inputs/2`) are what the project's sources name and the
  callbacks of the behaviours it implements, read from the project the
  run analyzes (`c:Argus.Analysis.project_inputs/1`), built in the
  current `Mix.env/0`, or rebar3's default profile outside Mix. The
  build keeps what each source file and beam said, by its bytes
  (`Argus.Design.cache_dir/1`), so a compile reads only those that
  changed. Its options are the project's `design:` (`Argus.Config`).
  Where there is no project the review can read, it reports nothing.

  Each kind of finding is an analysis of its own name, reported under
  it. The kinds that state nothing untrue of the projects the review was
  checked against run by default: an export only its own module calls
  (`private_candidate`), a parameter every call gives one constant
  (`constant_argument`), a parameter a function only hands on, which
  nothing reads (`unread_parameter`), and an option a function reads
  that no call gives (`unpassed_option`). The others run where they are named beside the
  set (`analyses: [:default, :unused_export]`): a caller the review
  cannot see makes them wrong at times. The module's own name,
  `design`, stands for its default kinds.

  Every finding is `:info`: a design review's lead, never a defect.
  `mix argus.design` writes every kind as a report, with what to check
  before acting on each.
  """

  @behaviour Argus.Analysis

  alias Argus.Findings

  @impl true
  def name, do: :design

  @impl true
  def description,
    do:
      "design review: unused and test-only exports, constant arguments, " <>
        "servers without state, stale docs"

  # Each kind, the name its findings are reported under, and whether it
  # runs by default.
  @kinds [
    private_candidate: [doc: "exports only their own module calls", default: true],
    constant_argument: [doc: "parameters every call gives one constant", default: true],
    unread_parameter: [
      doc: "parameters a function only hands on, which nothing reads",
      default: true
    ],
    unpassed_option: [doc: "options a function reads that no call gives", default: true],
    unread_config: [doc: "configuration keys no code reads", default: false],
    unused_export: [doc: "exports nothing calls or names", default: false],
    test_only_export: [doc: "exports only tests call", default: false],
    stateless_server: [doc: "GenServers whose process holds nothing", default: false],
    stale_doc_ref: [doc: "docs naming functions nothing defines", default: false]
  ]

  @impl true
  def analyses(_options), do: @kinds

  @impl true
  def rules, do: Argus.Design.Rules

  @impl true
  def extractors, do: []

  # The project the run analyzes, built in the current Mix environment
  # (or rebar3's default profile, outside Mix). Where there is none the
  # review can read (a Gleam project, one not compiled), every input is
  # empty and the rules report nothing (`Argus.Design.Rules`'s
  # `reviewed`): a run that names the analysis by default is no worse
  # for it.
  @impl true
  def project_inputs(%{root: root}) do
    case project(root) do
      {:ok, project} ->
        {rows, _consumers} = Argus.Design.inputs(project, cache: Argus.Design.cache_dir(project))
        rows

      :none ->
        Map.new(Argus.Analysis.Packaged.own_inputs(__MODULE__), &{&1, []})
    end
  end

  defp project(root) do
    {:ok, Argus.Design.project(root, env: env())}
  rescue
    ArgumentError -> :none
  end

  defp env, do: if(Code.ensure_loaded?(Mix), do: to_string(Mix.env()), else: "dev")

  @impl true
  def output_relations do
    [
      %{
        name: :unused_export,
        fields: [{:func, :symbol, "the exported function"}],
        doc: "An exported function nothing calls, captures, routes to or names."
      },
      %{
        name: :private_candidate,
        fields: [
          {:func, :symbol, "the exported function"},
          {:templates, :number, "1 where only templates or a macro's code in its module call it"}
        ],
        key: [:func],
        doc: "An exported function only its own module calls."
      },
      %{
        name: :test_only_export,
        fields: [
          {:func, :symbol, "the exported function"},
          {:local, :number, "1 where its own module calls it too"}
        ],
        key: [:func],
        doc: "An exported function only tests name."
      },
      %{
        name: :constant_argument,
        fields: [
          {:func, :symbol, "the function"},
          {:pos, :number, "the parameter's position, from 0"},
          {:value, :symbol, "the constant every call gives it"},
          {:sites, :number, "the calls"}
        ],
        key: [:func, :pos],
        doc: "A parameter every call gives the same constant."
      },
      %{
        name: :unread_parameter,
        fields: [
          {:func, :symbol, "the function"},
          {:pos, :number, "the parameter's position, from 0"}
        ],
        key: [:func, :pos],
        doc: "A parameter a function only hands on, which nothing down the line reads."
      },
      %{
        name: :unpassed_option,
        fields: [
          {:func, :symbol, "the function reading the option"},
          {:pos, :number, "its parameter holding the options, from 0"},
          {:key, :symbol, "the option"}
        ],
        key: [:func, :pos, :key],
        doc: "An option a function reads that no call of it gives."
      },
      %{
        name: :unread_config,
        fields: [
          {:app, :symbol, "the application"},
          {:key, :symbol, "the key"},
          {:file, :symbol, "the configuration file setting it"},
          {:line, :number, "its line"}
        ],
        key: [:app, :key, :file],
        doc: "A key the configuration sets for the project's own application that no code reads."
      },
      %{
        name: :stateless_server,
        fields: [
          {:mod, :symbol, "the GenServer"},
          {:handlers, :symbol, "call | cast | init: what it handles"}
        ],
        doc: "A GenServer whose process holds nothing."
      },
      %{
        name: :stale_doc_ref,
        fields: [
          {:where, :symbol, "the module whose docs name it, or the guide's file"},
          {:names, :symbol, "the function named"},
          {:exists, :symbol, "the arities of the name that exist"}
        ],
        key: [:where, :names],
        doc: "A doc names a function nothing defines."
      }
    ]
  end

  # Each row is reported under its relation's name: the kind's.
  @impl true
  def finding(relation, row), do: {relation, build(relation, row)}

  defp build(:unused_export, [func]) do
    Findings.new(:info, "Unused export", "Nothing calls, captures or names #{func}.",
      at: Findings.at_func(func),
      help: ["delete #{func}, after checking no caller builds its name at run time"]
    )
  end

  defp build(:private_candidate, [func, templates]) do
    detail =
      if templates == 1,
        do: "Only templates or a macro's code in its module call #{func}.",
        else: "Only its own module calls #{func}."

    Findings.new(:info, "Export only its module calls", detail,
      at: Findings.at_func(func),
      help: ["make #{func} private (defp)"]
    )
  end

  defp build(:test_only_export, [func, local]) do
    {detail, help} =
      if local == 1,
        do:
          {"Tests call #{func} from outside its module; only its module calls it otherwise.",
           "test through the module's interface and make #{func} private, or keep it if testing it alone is the point"},
        else:
          {"Only tests call #{func}: the program never does.",
           "delete #{func} and its tests, or move it to test/support"}

    Findings.new(:info, "Export only tests use", detail, at: Findings.at_func(func), help: [help])
  end

  defp build(:constant_argument, [func, pos, value, sites]) do
    Findings.new(
      :info,
      "Constant argument",
      "Every call of #{func} (#{sites}) gives parameter #{pos + 1} #{value}.",
      at: Findings.at_func(func),
      help: [
        "drop the parameter and say #{value} in #{func}; where it is a mode, ask whether the other is dead"
      ]
    )
  end

  defp build(:unread_parameter, [func, pos]) do
    Findings.new(
      :info,
      "Parameter nothing reads",
      "#{func} only hands its parameter #{pos + 1} on, and nothing it reaches reads it: " <>
        "what its callers give it does nothing.",
      at: Findings.at_func(func),
      help: ["drop the parameter from #{func} and the functions it hands it to"]
    )
  end

  defp build(:unpassed_option, [func, pos, key]) do
    Findings.new(
      :info,
      "Option no call gives",
      "#{func} reads the option `#{key}:` of its parameter #{pos + 1}, and no call of it " <>
        "gives one: the read's default is all it answers.",
      at: Findings.at_func(func),
      help: ["say the default in #{func} and drop the option, unless a caller is coming"]
    )
  end

  defp build(:unread_config, [app, key, file, line]) do
    Findings.new(
      :info,
      "Configuration nothing reads",
      "#{file}:#{line} sets #{key} of #{app}'s environment, and no code reads it: " <>
        "a misspelt key, or one whose reader is gone.",
      help: ["check the key's spelling against its reader, or drop it from #{file}"]
    )
  end

  defp build(:stateless_server, [mod, handlers]) do
    help =
      case handlers do
        "call" -> "make its calls plain functions"
        "cast" -> "run its casts under a Task.Supervisor"
        "init" -> "run its init/1 as a function the application calls as it starts"
      end

    Findings.new(
      :info,
      "Server without state",
      "#{mod}'s process holds nothing: no callback changes its state, and it owns no " <>
        "table, timer, monitor, link or port.",
      at: Findings.at_module(mod),
      help: [help <> ", unless serialising its callers is the point"]
    )
  end

  defp build(:stale_doc_ref, [where, names, exists]) do
    there = if exists == "", do: "nothing of the name", else: exists
    # A guide is a file, not a module: its finding has no module to sit at.
    at =
      if String.contains?(where, "/") or Path.extname(where) == ".md",
        do: [],
        else: [at: Findings.at_module(where)]

    Findings.new(
      :info,
      "Doc names a missing function",
      "#{where}'s docs name #{names}: there is #{there}.",
      at ++ [help: ["point the doc at what replaced #{names}, or drop it"]]
    )
  end
end
