defmodule Argus.Design.ProjectTest do
  # Real projects on disk: compiled, in a git repository, read as the
  # review reads them.
  # Not async: the projects' modules are compiled and loaded by name.
  use ExUnit.Case, async: false

  alias Argus.Design.Sources

  @moduletag :tmp_dir

  defp write!(dir, files) do
    for {path, text} <- files do
      path = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, text)
    end
  end

  defp git!(dir, args) do
    {out, 0} =
      System.cmd("git", ["-C", dir | args],
        stderr_to_stdout: true,
        env: [
          {"GIT_AUTHOR_NAME", "t"},
          {"GIT_AUTHOR_EMAIL", "t@example.com"},
          {"GIT_COMMITTER_NAME", "t"},
          {"GIT_COMMITTER_EMAIL", "t@example.com"},
          {"GIT_CONFIG_GLOBAL", "/dev/null"}
        ]
      )

    out
  end

  defp commit!(dir, subject) do
    git!(dir, ["add", "-A"])
    git!(dir, ["commit", "-q", "--no-gpg-sign", "-m", subject])
  end

  defp compile_elixir!(dir, app, files) do
    ebin = Path.join([dir, "_build", "dev", "lib", app, "ebin"])
    File.mkdir_p!(ebin)
    paths = Enum.map(files, &Path.join(dir, &1))
    # Each test compiles the same modules again.
    Code.put_compiler_option(:ignore_module_conflict, true)

    {:ok, _modules, _warnings} =
      Kernel.ParallelCompiler.compile_to_path(paths, ebin, return_diagnostics: true)
  end

  describe "a Mix project" do
    # In a directory of its own, for projects beside it.
    setup %{tmp_dir: tmp} do
      dir = Path.join(tmp, "lib_app")

      write!(dir, %{
        "mix.exs" => """
        defmodule DesignE2E.MixProject do
          use Mix.Project
          def project, do: [app: :design_e2e, version: "0.1.0", argus: [design: [kind: :library]]]
          def application, do: [mod: {DesignE2E.A, []}]
        end
        """,
        "lib/a.ex" => """
        defmodule DesignE2E.A do
          def start(_type, _args), do: DesignE2E.B.run()
          def statuses, do: [:draft, :sent]
        end
        """,
        "lib/b.ex" => """
        defmodule DesignE2E.B do
          def run, do: {:ok, self()}
          def labels, do: %{draft: "Draft", sent: "Sent"}
        end
        """,
        "lib/c.ex" => """
        defmodule DesignE2E.C do
          @on_load :loaded
          def loaded, do: :ok
          def only_tested, do: :ok
        end
        """,
        "test/c_test.exs" => """
        defmodule DesignE2E.CTest do
          use ExUnit.Case
          test "c", do: assert DesignE2E.C.only_tested() == :ok
        end
        """
      })

      compile_elixir!(dir, "design_e2e", ~w[lib/a.ex lib/b.ex lib/c.ex])
      git!(dir, ["init", "-q"])
      commit!(dir, "start")
      %{root: dir}
    end

    test "reads its beams, sources and configuration", %{root: dir} do
      project = Argus.Design.project(dir)
      assert project.apps == ["design_e2e"]
      assert project.kind == :application
      assert project.repo == dir

      # `kind: :library` is the project's own, read from its mix.exs
      # without running it; the command line's say otherwise.
      assert Argus.Design.options(project)[:kind] == :library
      assert Argus.Design.options(project, kind: :application)[:kind] == :application

      {rows, _consumers} = Argus.Design.inputs(project, kind: :application)

      assert ["DesignE2E.C", "only_tested", "test"] in rows["source_ref"]
      assert ["DesignE2E.C", "lib/c.ex"] in rows["module_file"]
      # The loader calls an `@on_load` function.
      assert ["DesignE2E.C", "loaded", 0] in rows["entry_mfa"]
      assert rows["project_kind"] == [["application"]]
    end

    test "what its build keeps is what a fresh read finds, and an edited file is read again",
         %{root: dir} do
      project = Argus.Design.project(dir)
      cache = Argus.Design.cache_dir(project)
      assert cache == Path.join([dir, "_build", "dev", "argus_design"])

      {fresh, _} = Argus.Design.inputs(project)
      {first, _} = Argus.Design.inputs(project, cache: cache)
      {kept, _} = Argus.Design.inputs(project, cache: cache)
      assert first == fresh
      assert kept == fresh

      assert File.ls!(cache) |> Enum.map(&String.replace(&1, ~r/-.*/, "")) |> Enum.sort() ==
               ["beams", "sources"]

      # The test no longer calls only_tested/0: its source names nothing.
      write!(dir, %{
        "test/c_test.exs" => """
        defmodule DesignE2E.CTest do
          use ExUnit.Case
          test "c", do: assert DesignE2E.C.loaded() == :ok
        end
        """
      })

      {edited, _} = Argus.Design.inputs(project, cache: cache)
      refute ["DesignE2E.C", "only_tested", "test"] in edited["source_ref"]
      assert ["DesignE2E.C", "loaded", "test"] in edited["source_ref"]
      assert edited == elem(Argus.Design.inputs(project), 0)
    end

    test "a sibling that depends on it, by app or by path, is a consumer", %{tmp_dir: parent} do
      write!(parent, %{
        "by_app/mix.exs" => ~s|defp deps, do: [{:design_e2e, "~> 0.1"}]|,
        "by_app/lib/use.ex" =>
          "defmodule ByApp do\n  def go, do: DesignE2E.C.only_tested()\nend\n",
        "by_path/mix.exs" => ~s|defp deps, do: [{:other_name, path: "../lib_app"}]|,
        "erlang/rebar.config" => "{deps, [{design_e2e, \"0.1.0\"}]}.\n",
        "erlang/src/use.erl" => "-module(use).\ngo() -> 'Elixir.DesignE2E.B':labels().\n",
        "unrelated/mix.exs" => ~s|defp deps, do: [{:jason, "~> 1.0"}]|
      })

      project = Argus.Design.project(Path.join(parent, "lib_app"))
      {rows, consumers} = Argus.Design.inputs(project)

      assert Enum.map(consumers, &Path.basename/1) |> Enum.sort() ==
               ~w[by_app by_path erlang]

      assert ["DesignE2E.C", "only_tested", "lib"] in rows["source_ref"]
      assert ["DesignE2E.B", "labels", "lib"] in rows["source_ref"]

      # Named, the consumers are those alone.
      {_rows, consumers} = Argus.Design.inputs(project, consumers: [Path.join(parent, "by_app")])
      assert Enum.map(consumers, &Path.basename/1) == ["by_app"]
    end

    test "an argus: keyword computed in project/0 cannot be read from outside", %{root: dir} do
      File.write!(Path.join(dir, "mix.exs"), """
      defmodule DesignE2E.MixProject do
        use Mix.Project
        def project, do: [app: :design_e2e, argus: [design: [consumers: [String.duplicate(".", 2)]]]]
      end
      """)

      error =
        assert_raise Argus.ConfigError, fn -> Argus.Design.options(Argus.Design.project(dir)) end

      assert error.message =~ "computes String.duplicate(\".\", 2)"
    end
  end

  describe "a rebar3 project" do
    setup %{tmp_dir: dir} do
      write!(dir, %{
        "rebar.config" =>
          "{argus, [{design, [{kind, application}, {consumers, [\"../nowhere\"]}]}]}.\n",
        "src/e2e.app.src" =>
          ~s|{application, e2e, [{vsn, "0.1.0"}, {modules, []}, {licenses, ["MIT"]}]}.\n|,
        "src/e2e.erl" => """
        %% @doc The API.
        -module(e2e).
        -export([api/0, internal/1, spawned/0]).

        api() -> spawn_link(?MODULE, spawned, []), e2e_impl:work(1).

        %% @private
        -spec internal(term()) -> ok.
        internal({A, [B, C]}) when A =:= B; B =:= C -> ok;
        internal(_) -> ok.

        spawned() -> ok.
        """,
        "src/e2e_impl.erl" => """
        %% @private
        -module(e2e_impl).
        -export([work/1, helper/0]).
        -define(CALL(M), M:work(0)).

        work(N) -> N.
        helper() -> fun e2e:api/0.

        -ifdef(TEST).
        tested() -> e2e:internal(x).
        -else.
        untested() -> e2e:spawned().
        -endif.
        """,
        "test/e2e_SUITE.erl" =>
          "-module(e2e_SUITE).\nall() -> [e2e_impl:helper(), {e2e, api, []}].\n",
        "README.md" =>
          "Call `e2e:api/0`, not `e2e:gone/2` or `other:thing/1`; it returns `e2e:result()`.\n",
        "NEWS.md" => "`e2e:removed/1` is gone.\n"
      })

      ebin = Path.join([dir, "_build", "default", "lib", "e2e", "ebin"])
      File.mkdir_p!(ebin)

      for src <- ~w[e2e e2e_impl] do
        {:ok, _} = :compile.file(~c"#{dir}/src/#{src}.erl", outdir: ~c"#{ebin}", debug_info: true)
      end

      :ok
    end

    test "is an application where one of its apps is no package, or where it says so", %{
      tmp_dir: dir
    } do
      write!(dir, %{
        "apps/broker/src/broker.app.src" => "{application, broker, [{mod, {broker, []}}]}.\n"
      })

      File.mkdir_p!(Path.join([dir, "_build", "default", "lib", "broker", "ebin"]))
      assert Argus.Design.project(dir).kind == :application

      File.write!(Path.join(dir, "rebar.config"), "{argus, [{design, [{kind, library}]}]}.\n")
      {rows, _consumers} = Argus.Design.inputs(Argus.Design.project(dir))
      assert rows["project_kind"] == [["library"]]
    end

    test "is found by its rebar.config and its .app.src", %{tmp_dir: dir} do
      project = Argus.Design.project(dir)
      assert project.apps == ["e2e"]
      assert project.ebins == [Path.join([dir, "_build", "default", "lib", "e2e", "ebin"])]
      # Hex keeps a package's metadata in its .app.src.
      assert project.kind == :library
      assert Enum.map(project.tests, &Path.relative_to(&1, dir)) == ["test"]

      options = Argus.Design.options(project)
      assert options[:kind] == :application
      assert options[:consumers] == [Path.expand("../nowhere", dir)]
    end

    test "its sources name calls, specs, test code and what edoc hides", %{tmp_dir: dir} do
      project = Argus.Design.project(dir)
      sources = Sources.read(project, MapSet.new([:e2e, :e2e_impl]))

      refs = MapSet.to_list(sources.refs)
      assert {:e2e_impl, :work, "lib"} in refs
      assert {:e2e, :api, "lib"} in refs
      # `?MODULE` in a spawn, a call in `-else` of `-ifdef(TEST)`.
      assert {:e2e, :spawned, "lib"} in refs
      # Under `-ifdef(TEST)`, and in a suite: a test's.
      assert {:e2e, :internal, "test"} in refs
      assert {:e2e_impl, :helper, "test"} in refs
      assert {:e2e, :api, "test"} in refs
      refute Enum.any?(refs, &match?({:e2e, :internal, "lib"}, &1))

      # The function under `@private`, past its `-spec`, with its arity
      # read over nested patterns; the module whose header says it.
      assert MapSet.to_list(sources.hidden) |> Enum.sort() == [:e2e_impl, {:e2e, :internal, 1}]

      assert {"README.md", :e2e, :gone, 2, nil} in sources.doc_refs
      refute Enum.any?(sources.doc_refs, &match?({_, :other, _, _, _}, &1))
      assert sources.unreadable == []
    end

    test "its sources name states, handlers, calls through a variable, callbacks and includes",
         %{tmp_dir: dir} do
      write!(dir, %{
        "include/e2e_records.hrl" => "-record(conn, {id}).\n",
        "src/e2e_fsm.erl" => """
        -module(e2e_fsm).
        -include("e2e_records.hrl").
        -ifdef(TEST).
        -include_lib("eunit/include/eunit.hrl").
        -endif.
        -export([start_link/0, init/1, handle_call/3, idle/3, busy/3, to_html/2,
                 content_types_provided/2, system_continue/3, via/1, unused/0]).

        start_link() -> gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).
        init([]) -> {ok, idle, #conn{id = 1}}.
        handle_call(_, _, S) -> {next_state, busy, S}.
        idle(_, _, S) -> {keep_state, S}.
        busy(_, _, S) -> sys:handle_system_msg(x, y, z, ?MODULE, [], S).
        content_types_provided(R, S) -> {[{<<"text/html">>, to_html}], R, S}.
        to_html(R, S) -> {supervisor, R, S}.
        system_continue(_, _, _) -> ok.
        via(Mod) -> Mod:dispatched(1), apply(Mod, applied, []), {hook, e2e, api, 0}.
        %% `e2e`'s `unused`, not this module's.
        unused() -> spawn(e2e, unused, []).
        """,
        "priv/e2e.schema" =>
          ~s|{translation, "x", fun(C) -> #{"#"}{formatter => {e2e_fmt, #{"#"}{}}, w => e2e_impl:work(C)} end}.\n|,
        "test/e2e_fsm_SUITE.erl" =>
          "-module(e2e_fsm_SUITE).\n-import(e2e_fsm, [via/1]).\nall() -> via(x).\n",
        "src/e2e_fmt.erl" => """
        -module(e2e_fmt).
        -export([format/2, check_config/1, internal/0]).
        format(_, _) -> "".
        check_config(_) -> ok.
        internal() -> ok.
        -ifdef(TEST).
        internal_test() -> internal().
        -endif.
        """
      })

      program = MapSet.new([:e2e, :e2e_impl, :e2e_fsm, :e2e_fmt])
      sources = Sources.read(Argus.Design.project(dir), program)
      refs = MapSet.to_list(sources.refs)

      # The states and the content handler, named by atom in the module.
      for f <- [:idle, :busy, :to_html], do: assert({:e2e_fsm, f, "lib"} in refs)
      refute {:e2e_fsm, :unused, "lib"} in refs
      # A cuttlefish schema's translation, and a hook's `{Hook, Mod, Fun, _}`.
      assert {:e2e_impl, :work, "lib"} in refs
      assert {:e2e, :api, "lib"} in refs
      # A logger formatter's callbacks; a suite's `-import`; a call
      # under `-ifdef(TEST)` in the module's own source.
      assert {:e2e_fmt, :format, "lib"} in refs
      assert {:e2e_fmt, :check_config, "lib"} in refs
      assert {:e2e_fsm, :via, "test"} in refs
      assert {:e2e_fmt, :internal, "test"} in refs
      refute {:e2e_fmt, :internal, "lib"} in refs

      assert {:dispatched, 1, "lib"} in sources.dynamic
      assert {:applied, nil, "lib"} in sources.dynamic
      assert {:e2e_fsm, :test, 0} in sources.entries

      # Started as a gen_server with no `-behaviour`, handed to `sys`, and
      # tagging a tuple with a behaviour.
      for b <- [:gen_server, :sys, :supervisor], do: assert({:e2e_fsm, b} in sources.tagged)

      ebin = Path.join([dir, "_build", "default", "lib", "e2e", "ebin"])

      opts = [:return_errors, outdir: ~c"#{ebin}", i: ~c"#{dir}/include"]
      assert {:ok, _} = :compile.file(~c"#{dir}/src/e2e_fsm.erl", opts)

      {rows, _consumers} = Argus.Design.inputs(Argus.Design.project(dir))

      entries = for [":e2e_fsm", f, a] <- rows["entry_mfa"], do: {f, a}
      assert {"handle_call", 3} in entries
      assert {"system_continue", 3} in entries
    end

    test "its inputs hide what edoc hides and spell docs as Erlang does", %{tmp_dir: dir} do
      {rows, _consumers} = Argus.Design.inputs(Argus.Design.project(dir))

      assert Enum.sort(rows["source_hidden"]) == [
               [":e2e", "internal", 1],
               [":e2e_impl", "helper", 0],
               [":e2e_impl", "work", 1]
             ]

      assert rows["stale_doc"] == [["README.md", "e2e:gone/2", ""]]
    end
  end

  test "Elixir sources name functions in arguments, handlers, quotes, templates and mix.exs", %{
    tmp_dir: dir
  } do
    write!(dir, %{
      "mix.exs" =>
        "defmodule App.MixProject do\n  def project, do: [version: App.Version.get()]\nend\n",
      "lib/a.ex" => """
      defmodule App.A do
        alias App.{B, Web}

        def go(sup, conn) do
          Task.Supervisor.start_child(sup, B, :spawned, [1], restart: :transient)
          apply(B, :applied, [])
          Web.Controller.call(conn, :show)
          :logger.add_handler(:mine, App.Handler, %{})
        end

        defmacro __using__(_) do
          quote do
            @scrub {unquote(__MODULE__), :scrubber, []}
            def storage_dir(_, _), do: "uploads"
            defoverridable storage_dir: 2
          end
        end
      end
      """,
      "config/config.exs" => "config :logger, handlers: [{:handler, :other, App.Other, %{}}]\n",
      "test/support/data_case.ex" => """
      defmodule App.DataCase do
        use ExUnit.CaseTemplate
        using do
          quote do
            import App.Factory
          end
        end
      end
      """,
      "test/a_test.exs" => """
      defmodule App.ATest do
        use App.DataCase, async: true
        test "a", do: insert_thing()
      end
      """,
      "deps/waffle/lib/storage.ex" => """
      defmodule Waffle.Definition.Storage do
        defmacro __using__(_) do
          quote do
            defoverridable [filename: 2, bucket: 0]
          end
        end
      end
      """
    })

    program =
      MapSet.new([
        App.A,
        App.B,
        App.Web.Controller,
        App.Handler,
        App.Other,
        App.Factory,
        App.Version
      ])

    project = %Argus.Design.Project{
      root: dir,
      apps: ["app"],
      ebins: [],
      deps: [],
      kind: :application,
      repo: nil,
      sources: [Path.join(dir, "lib"), Path.join(dir, "config")],
      tests: [Path.join(dir, "test")]
    }

    sources = Sources.read(project, program)
    refs = MapSet.to_list(sources.refs)

    for {m, f} <- [
          {App.B, :spawned},
          {App.B, :applied},
          {App.Web.Controller, :show},
          {App.Handler, :log},
          {App.Handler, :adding_handler},
          {App.Other, :log},
          {App.A, :scrubber},
          {App.Version, :get}
        ],
        do: assert({m, f, "lib"} in refs, "#{inspect(m)}.#{f}")

    # The case template's import reaches the test's unqualified call.
    assert {App.Factory, :insert_thing, "test"} in refs

    assert {App.A, :storage_dir, 2} in sources.overridable
    assert {Waffle.Definition.Storage, :filename, 2} in sources.overridable
    assert {Waffle.Definition.Storage, :bucket, 0} in sources.overridable
  end

  test "a directory that is no project says so", %{tmp_dir: dir} do
    assert_raise ArgumentError, ~r/no mix.exs and no rebar.config/, fn ->
      Argus.Design.project(dir)
    end
  end

  test "the analysis reads nothing of a directory that is no project", %{tmp_dir: dir} do
    rows = Argus.Design.Analysis.project_inputs(%{root: dir})

    assert Enum.sort(Map.keys(rows)) ==
             Enum.sort(Argus.Analysis.Packaged.own_inputs(Argus.Design.Analysis))

    assert Enum.all?(rows, fn {_relation, rows} -> rows == [] end)
  end
end
