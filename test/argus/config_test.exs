defmodule Argus.ConfigTest do
  use ExUnit.Case, async: true

  alias Argus.Config
  alias Argus.Config.Source

  doctest Argus.Config, only: [ignore_hint: 2]

  @design [:private_candidate, :constant_argument, :unread_parameter, :unpassed_option]

  test "the default analyses are argus's default set, with the design review's default kinds" do
    config = Config.load([])
    {:ok, default} = Argus.Analysis.set(:default)

    assert config.analyses == default ++ @design
    assert config.analyses == Config.load(analyses: [:default]).analyses
    assert %{design: %{spec: Argus.Design.Analysis}} = config.packaged
  end

  test "a kind of the design review's beside the default set runs too" do
    {:ok, default} = Argus.Analysis.set(:default)

    assert Config.load(analyses: [:default, :unused_export]).analyses ==
             default ++ @design ++ [:unused_export]
  end

  test "a list that leaves the default set out leaves the design review out" do
    config = Config.load(analyses: [:mailbox])
    assert config.analyses == [:mailbox]
    assert config.packaged == %{}
  end

  test "a named set expands to its members, once" do
    {:ok, security} = Argus.Analysis.set(:security)
    assert Config.load(analyses: [:security, :exposure]).analyses == security
  end

  test "the check-then-act races are one concern, run by default" do
    assert :races in Config.load([]).analyses
    assert Config.load(severity: [races: :error]).severity == %{races: :error}

    e = assert_raise(Argus.ConfigError, fn -> Config.load(analyses: [:registry_race]) end)
    assert e.message =~ ":registry_race is a finding of the :races analysis"
  end

  test "a relation named where its analysis goes names the analysis" do
    e = assert_raise(Argus.ConfigError, fn -> Config.load(analyses: [:coupling, :call_cycle]) end)
    assert e.key == [:analyses]
    assert e.message =~ "unknown analyses [:call_cycle]"
    assert e.message =~ ":call_cycle is a finding of the :blocking analysis"
    assert e.message =~ "did you mean :blocking?"
  end

  # A package's analysis is named by its module: one that is not
  # compiled in this environment reads as a name nobody has, and the
  # message says which it is.
  test "a module that is not loaded where an analysis goes is said to be one" do
    e =
      assert_raise(Argus.ConfigError, fn -> Config.load(analyses: [:default, No.Such.Package]) end)

    assert e.message =~ "unknown analyses [No.Such.Package]"
    assert e.message =~ "No.Such.Package is a module that is not loaded here"
    assert e.message =~ "`only:`"

    # A misspelt name is no module, and is told nothing of modules.
    e = assert_raise(Argus.ConfigError, fn -> Config.load(analyses: [:mailbx]) end)
    refute e.message =~ "not loaded"
  end

  test "one name stands for a list of it, as a run takes it" do
    assert Config.load(analyses: :all).analyses == Config.load(analyses: [:all]).analyses
    assert Config.load(analyses: :mailbox).analyses == [:mailbox]

    assert_raise Argus.ConfigError, ~r/analyses must be a list of atoms/, fn ->
      Config.load(analyses: "mailbox")
    end
  end

  test "a name resembling a relation names the relation and its analysis" do
    e = assert_raise(Argus.ConfigError, fn -> Config.load(severity: [call_cycles: :error]) end)
    assert e.key == [:severity, :call_cycles]
    assert e.message =~ ":call_cycle is a finding of the :blocking analysis"
  end

  test "an unknown analysis fails with the concerns and the sets" do
    assert_raise Argus.ConfigError,
                 ~r/unknown analyses \[:nonsense\].*or a set: \[:all, :default/s,
                 fn ->
                   Config.load(analyses: [:coupling, :nonsense])
                 end
  end

  describe "validation" do
    defp error(raw) do
      assert_raise Argus.ConfigError, fn -> Config.load(raw) end
    end

    test "a misspelled severity key fails and suggests the concern" do
      e = error(severity: [mailbx: :error])
      assert e.key == [:severity, :mailbx]
      assert e.message =~ "severity names unknown analysis :mailbx"
      assert e.message =~ "did you mean :mailbox?"
      assert e.message =~ ":argus → :severity → :mailbx"
    end

    test "a severity keyed by a set applies to every member; later entries win" do
      {:ok, default} = Argus.Analysis.set(:default)

      severity = Config.load(severity: [default: :error, mailbox: :info]).severity

      assert Map.keys(severity) |> Enum.sort() == Enum.sort(default)
      assert severity.mailbox == :info
      assert severity.coupling == :error
    end

    test "a severity level outside error/warning/info fails and suggests one" do
      e = error(severity: [mailbox: :warn])
      assert e.key == [:severity, :mailbox]
      assert e.message =~ "did you mean :warning?"
    end

    test "severity must be a keyword list" do
      assert error(severity: :error).key == [:severity]
      assert error(severity: [:mailbox]).key == [:severity]
    end

    test "ignore must be a keyword list with known keys" do
      e = error(ignore: :nope)
      assert e.key == [:ignore]
      assert e.message =~ "ignore must be a keyword list, got: :nope"

      e = error(ignore: [module: [~r/Gen/]])
      assert e.key == [:ignore, :module]
      assert e.message =~ "unknown ignore key :module"
      assert e.message =~ "did you mean :modules?"
    end

    test "ignore findings takes an analysis and a module or a function, sets expanded" do
      config =
        Config.load(
          ignore: [findings: [{:shutdown, MyApp.Writer}, {:otp, {MyApp.Reading, :retry, 2}}]]
        )

      {:ok, otp} = Argus.Analysis.set(:otp)

      assert config.ignore_findings == [
               %{entry: {:shutdown, MyApp.Writer}, analyses: [:shutdown], target: MyApp.Writer},
               %{
                 entry: {:otp, {MyApp.Reading, :retry, 2}},
                 analyses: otp,
                 target: {MyApp.Reading, :retry, 2}
               }
             ]

      assert Config.load([]).ignore_findings == []
    end

    test "an ignored function covers the funs and comprehensions written in it" do
      config = Config.load(ignore: [findings: [{:shutdown, {MyApp.Writer, :run, 1}}]])
      finding = &%{analysis: :shutdown, module: MyApp.Writer, mfa: {MyApp.Writer, &1, 1}}

      assert Config.ignores_finding?(config, finding.(:run))
      assert Config.ignores_finding?(config, finding.(:"-run/1-fun-0-"))
      assert Config.ignores_finding?(config, finding.(:"-run/1-lc$^0/1-0-"))
      refute Config.ignores_finding?(config, finding.(:"-other/1-fun-0-"))
      refute Config.ignores_finding?(config, %{finding.(:run) | analysis: :races})

      assert Config.ignore_hint(config, finding.(:"-run/1-fun-0-")) =~
               "add {:shutdown, {MyApp.Writer, :run, 1}}"
    end

    test "ignore findings names a known analysis, and a module or a function" do
      e = error(ignore: [findings: [{:shutdwn, MyApp.Writer}]])
      assert e.key == [:ignore, :findings]
      assert e.message =~ "ignore findings names unknown analysis :shutdwn"
      assert e.message =~ "did you mean :shutdown?"

      e = error(ignore: [findings: [{:shutdown, "MyApp.Writer"}]])
      assert e.key == [:ignore, :findings]

      assert e.message =~
               "ignore findings takes {analysis, module} or {analysis, {module, function, arity}}"

      assert error(ignore: [findings: [{:shutdown, {MyApp.Writer, :start}}]]).key ==
               [:ignore, :findings]

      assert error(ignore: [findings: [:shutdown]]).key == [:ignore, :findings]
      assert error(ignore: [findings: :shutdown]).message =~ "ignore findings must be a list"
    end

    test "an unknown top-level key suggests the known one" do
      e = error(analysis: [:mailbox])
      assert e.key == [:analysis]
      assert e.message =~ "did you mean :analyses?"
    end

    test "the design review's options are validated, in either spelling" do
      assert Config.load([]).design == %{}

      assert Config.load(design: [consumers: ["../web"], kind: :library]).design ==
               %{consumers: ["../web"], kind: :library}

      erlang = Config.load([{:design, [{:baseline, ~c"held.txt"}]}], {:rebar3, "rebar.config"})
      assert erlang.design == %{baseline: "held.txt"}

      e = error(design: [consumer: ["../web"]])
      assert e.key == [:design, :consumer]
      assert e.message =~ "did you mean :consumers?"

      assert error(design: [consumers: "../web"]).key == [:design, :consumers]
      assert error(design: :on).key == [:design]
      assert Config.load(design: [kind: :library]).design == %{kind: :library}
      assert error(design: [kind: :service]).key == [:design, :kind]
    end

    test "a config that is not a keyword list fails" do
      assert error(:all).key == []
      assert error([:mailbox]).key == []
    end

    test "a misspelled analysis suggests the concern" do
      e = error(analyses: [:coupling, :mailbx])
      assert e.message =~ "unknown analyses [:mailbx]"
      assert e.message =~ "did you mean :mailbox?"
    end

    test "an enum value suggests its closest member" do
      e = error(fail_on: :warnings)
      assert e.key == [:fail_on]
      assert e.message =~ "did you mean :warning?"
    end

    test "prints like Mix.Error, without a stacktrace" do
      assert %Argus.ConfigError{mix: true} = error(engine: :maybe)
    end
  end

  describe "priors" do
    test "off by default, a bare mode or a keyword with mode: and Argus.Priors options" do
      assert Config.load([]).priors == %{mode: :off, opts: []}
      assert Config.load(priors: :cached_only).priors == %{mode: :cached_only, opts: []}

      assert Config.load(
               priors: [mode: :cached_only, cassette: "priors.jsonl", model: "jev-1.13.0"]
             ).priors ==
               %{mode: :cached_only, opts: [cassette: "priors.jsonl", model: "jev-1.13.0"]}
    end

    test "an unknown mode or option fails naming the valid ones" do
      assert_raise Argus.ConfigError, ~r/priors must be :off, :cached_only, :live/, fn ->
        Config.load(priors: :sometimes)
      end

      assert_raise Argus.ConfigError, ~r/unknown priors key :threshold/, fn ->
        Config.load(priors: [mode: :cached_only, threshold: 900])
      end
    end

    # Live without a key: PriorsEnvTest, which runs alone (the key is the
    # VM's).
    test "live with an oracle of one's own needs no key" do
      assert %{mode: :live, opts: [oracle: Argus.Test.PriorOracle]} =
               Config.load(priors: [mode: :live, oracle: Argus.Test.PriorOracle]).priors
    end
  end

  describe "Erlang terms" do
    @describetag :tmp_dir

    test "rebar.config's {argus, [...]} is read, strings as charlists", %{tmp_dir: dir} do
      path = Path.join(dir, "rebar.config")

      File.write!(path, """
      {erl_opts, [debug_info]}.
      {argus, [
          {analyses, [coupling, mailbox]},
          {severity, [{mailbox, error}]},
          {ignore, [{modules, [my_gen, "^my_app_gen_"]}, {files, ["src/legacy/**"]},
                    {findings, [{shutdown, my_writer}, {races, {my_reading, retry, 2}}]}]},
          {priors, [{mode, cached_only}, {cassette, "priors.jsonl"}]}
      ]}.
      {argus_plugin, [{escript, "/usr/local/bin/argus"}]}.
      """)

      {raw, origin} = Source.rebar3(path)
      config = Config.load(raw, origin)

      assert config.analyses == [:coupling, :mailbox]
      assert config.severity == %{mailbox: :error}
      assert [:my_gen, %Regex{source: "^my_app_gen_"}] = config.ignore_modules
      assert config.ignore_files == ["src/legacy/**"]

      assert Enum.map(config.ignore_findings, & &1.entry) == [
               {:shutdown, :my_writer},
               {:races, {:my_reading, :retry, 2}}
             ]

      assert config.priors == %{mode: :cached_only, opts: [cassette: "priors.jsonl"]}
    end

    test "a rebar.config naming no argus configuration is the defaults", %{tmp_dir: dir} do
      path = Path.join(dir, "rebar.config")
      File.write!(path, "{erl_opts, [debug_info]}.\n")

      {raw, origin} = Source.rebar3(path)
      assert Config.load(raw, origin) == %{Config.load([]) | origin: {:rebar3, path}}
    end

    test "an error is spelled in Erlang and names the file", %{tmp_dir: dir} do
      path = Path.join(dir, "rebar.config")
      File.write!(path, "{argus, [{severity, [{mailbx, error}]}]}.\n")

      {raw, origin} = Source.rebar3(path)
      e = assert_raise Argus.ConfigError, fn -> Config.load(raw, origin) end

      assert e.message =~ "severity names unknown analysis mailbx"
      assert e.message =~ "did you mean mailbox?"
      assert e.message =~ "at: argus → severity → mailbx (in rebar.config)"
    end

    test "a plugin key under {argus, ...} points at {argus_plugin, ...}", %{tmp_dir: dir} do
      path = Path.join(dir, "rebar.config")
      File.write!(path, ~s({argus, [{escript, "/bin/argus"}]}.\n))

      {raw, origin} = Source.rebar3(path)
      e = assert_raise Argus.ConfigError, fn -> Config.load(raw, origin) end
      assert e.message =~ "the rebar3 plugin's own keys go under {argus_plugin, [...]}"
    end

    test "argus.config holds a list, or one tuple per key", %{tmp_dir: dir} do
      list = Path.join(dir, "list.config")
      File.write!(list, "[{analyses, [mailbox]}, {fail_on, warning}].\n")

      tuples = Path.join(dir, "tuples.config")
      File.write!(tuples, "{analyses, [mailbox]}.\n{fail_on, warning}.\n")

      for path <- [list, tuples] do
        {raw, origin} = Source.file(path)
        config = Config.load(raw, origin)
        assert {config.analyses, config.fail_on} == {[:mailbox], :warning}
      end
    end

    test "a file that does not parse fails naming it and the line", %{tmp_dir: dir} do
      path = Path.join(dir, "argus.config")
      File.write!(path, "{analyses, [mailbox]}\n")

      e = assert_raise Argus.ConfigError, fn -> Source.file(path) end
      assert e.message =~ "argus.config cannot be read as a configuration: line"
    end

    test "a string that is not a regex fails as one", %{tmp_dir: dir} do
      path = Path.join(dir, "argus.config")
      File.write!(path, ~s({ignore, [{modules, ["(unclosed"]}]}.\n))

      {raw, origin} = Source.file(path)
      e = assert_raise Argus.ConfigError, fn -> Config.load(raw, origin) end
      assert e.message =~ ~s(ignore modules: "(unclosed" is not a regex)
    end
  end

  describe "a Mix project's configuration" do
    test "argus: is read" do
      assert {[analyses: [:mailbox]], {:mix, _}} =
               Source.mix(compilers: [:argus], argus: [analyses: [:mailbox]])
    end
  end
end
