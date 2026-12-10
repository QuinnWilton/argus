defmodule Argus.DesignTest do
  use ExUnit.Case, async: true

  alias Argus.Design.Sources

  # The design rules, solved by the reference engine over hand-written
  # facts: each finding beside the case that must not be one.
  defp solve(inputs) do
    # Checked as FlowLog takes it (its interface too): a name its text
    # cannot hold fails here, not in a run.
    {:ok, program} = Herbrand.Check.elaborate(Herbrand.Link.link!(Argus.Design.Rules))
    empty = Map.new(Herbrand.Rules.inputs(Argus.Design.Rules), &{Atom.to_string(&1), []})
    {:ok, rows} = Herbrand.Reference.solve(program, Map.merge(empty, inputs))
    rows
  end

  defp fun(id), do: Argus.Values.function(id)

  defp ids(rows),
    do: rows |> Enum.map(fn [f | rest] -> [Argus.Values.function_id(f) | rest] end) |> Enum.sort()

  # A function's definition and kind: `exported` 1 or 0.
  defp defs(specs) do
    for {id, exported} <- specs, reduce: %{"function_def" => [], "function_kind" => []} do
      acc ->
        [mod, rest] = String.split(id, ":")
        [name, arity] = String.split(rest, "/")

        acc
        |> Map.update!(
          "function_def",
          &[[fun(id), mod, name, String.to_integer(arity), exported] | &1]
        )
        |> Map.update!("function_kind", &[[fun(id), "plain"] | &1])
    end
  end

  defp split(name_arity) do
    [name, arity] = String.split(name_arity, "/")
    [name, String.to_integer(arity)]
  end

  defp remote(id, caller, callee) do
    [mod, rest] = String.split(callee, ":")
    [name, arity] = String.split(rest, "/")
    [id, fun(caller), mod, name, String.to_integer(arity)]
  end

  defp local(id, caller, callee),
    do: [
      id,
      fun(caller),
      fun(callee),
      callee |> String.split("/") |> List.last() |> String.to_integer()
    ]

  describe "exports" do
    setup do
      inputs =
        defs([
          {"App.A:used/1", 1},
          {"App.A:dead/0", 1},
          {"App.A:helper/0", 1},
          {"App.A:tested/0", 1},
          {"App.A:opt/1", 1},
          {"App.A:opt/2", 1},
          {"App.A:storage_dir/2", 1},
          {"App.A:__waffle__/0", 1},
          {"App.C:storage_dir/2", 1},
          {"App.B:run/0", 1}
        ])
        |> Map.merge(%{
          "remote_call" => [
            remote("i1", "App.B:run/0", "App.A:used/1"),
            remote("i2", "App.B:run/0", "App.A:opt/1")
          ],
          "local_call" => [
            local("i3", "App.A:used/1", "App.A:helper/0"),
            local("i4", "App.A:opt/1", "App.A:opt/2")
          ],
          "tail_call" => [["i4"]],
          "macro_generated" => [
            [fun("App.A:__waffle__/0"), "Waffle.Definition"],
            [fun("App.C:storage_dir/2"), "Waffle.Definition"]
          ],
          "source_ref" => [["App.A", "tested", "test"]],
          "entry_mfa" => [["App.B", "run", 0]],
          "project_kind" => [["application"]]
        })

      %{inputs: inputs}
    end

    test "an export nothing uses, one only its module calls, one only tests name", %{
      inputs: inputs
    } do
      rows = solve(inputs)

      # `opt/2` is reached through its default stub, and `storage_dir/2`
      # overrides what `use Waffle.Definition` injects: neither is a finding.
      assert ids(rows["unused_export"]) == [["App.A:dead/0"]]
      assert ids(rows["private_candidate"]) == [["App.A:helper/0", 0]]
      assert ids(rows["test_only_export"]) == [["App.A:tested/0", 0]]
    end

    test "a library's documented export is its API, and only a hidden one is judged", %{
      inputs: inputs
    } do
      rows =
        solve(
          %{
            inputs
            | "project_kind" => [["library"]]
          }
          |> Map.put("doc_hidden", [[fun("App.A:helper/0")]])
        )

      assert rows["unused_export"] == []
      assert ids(rows["private_candidate"]) == [["App.A:helper/0", 0]]
    end

    test "a function calling itself is no caller, and a doctest keeps a function public", %{
      inputs: inputs
    } do
      inputs =
        inputs
        |> Map.update!("local_call", &[local("i5", "App.A:dead/0", "App.A:dead/0") | &1])
        |> Map.put("doctested", [["App.A", "helper", 0]])

      rows = solve(inputs)

      assert ids(rows["unused_export"]) == [["App.A:dead/0"]]
      # The doctest is helper's test and why it is public: no finding of
      # it but none either of a test reaching past the module.
      assert rows["private_candidate"] == []
      assert ids(rows["test_only_export"]) == [["App.A:tested/0", 0]]
    end

    test "an Erlang library's @private export is judged, a spawned one is used, a via registry's are entries",
         %{inputs: inputs} do
      inputs =
        defs([
          {"syn:register_name/2", 1},
          {"syn:whereis_name/1", 1},
          {"syn:send/2", 1},
          {"syn:loop/0", 1},
          {"syn:other/0", 1},
          {"plain:send/2", 1}
        ])
        |> Map.merge(inputs, fn _key, a, b -> a ++ b end)
        |> Map.merge(%{
          "project_kind" => [["library"]],
          "source_hidden" =>
            for(
              f <- ~w[register_name/2 whereis_name/1 send/2 loop/0 other/0],
              do: ["syn" | split(f)]
            ) ++
              [["plain", "send", 2]],
          "spawn_call" => [
            [
              "i9",
              fun("syn:other/0"),
              {:mod, "syn"},
              "loop",
              0,
              "spawn_link",
              fun("erlang:spawn_link/3"),
              "mfa",
              -1,
              2
            ]
          ],
          "convention_entry" => [
            ["whereis_name", "whereis_name", 1],
            ["whereis_name", "register_name", 2],
            ["whereis_name", "send", 2]
          ]
        })

      rows = solve(inputs)

      # `syn` is a `{via, syn, Name}` registry; `plain:send/2` is not.
      assert ids(rows["unused_export"]) == [["plain:send/2"], ["syn:other/0"]]
    end

    test "a local capture is a local call, and a macro's overridable an entry", %{inputs: inputs} do
      inputs =
        inputs
        # `{Task, &dead/0}` in its own module.
        |> Map.put("closure_def", [[fun("App.A:used/1"), fun("App.A:dead/0")]])
        # `use Waffle.Definition` wrote __waffle__/0 and lets storage_dir/2 be
        # written over: App.C writes it, and Waffle calls it.
        |> Map.put("written_over", [["Waffle.Definition", "storage_dir", 2]])

      rows = solve(inputs)
      assert rows["unused_export"] == []
      assert ids(rows["private_candidate"]) == [["App.A:dead/0", 0], ["App.A:helper/0", 0]]
    end

    test "what a generator wrote is not judged", %{inputs: inputs} do
      rows =
        solve(
          Map.merge(inputs, %{
            "module_file" => [["App.A", "lib/a.ex"]],
            "generated_file" => [["lib/a.ex"]]
          })
        )

      assert rows["unused_export"] == []
      assert rows["private_candidate"] == []
      assert rows["test_only_export"] == []
    end

    test "a name in the sources is a use the beams cannot show", %{inputs: inputs} do
      rows = solve(%{inputs | "source_ref" => [["App.A", "dead", "lib"] | inputs["source_ref"]]})
      assert rows["unused_export"] == []
    end
  end

  test "a parameter every call gives one constant, and one that varies" do
    inputs =
      defs([
        {"App.A:mode/2", 0},
        {"App.A:x/0", 1},
        {"App.A:y/0", 1},
        {"App.A:z/0", 1},
        {"App.A:varied/1", 0}
      ])
      |> Map.merge(%{
        "local_call" => [
          local("i1", "App.A:x/0", "App.A:mode/2"),
          local("i2", "App.A:y/0", "App.A:mode/2"),
          local("i3", "App.A:x/0", "App.A:varied/1"),
          local("i4", "App.A:z/0", "App.A:varied/1")
        ],
        "arg_term" => [
          ["i1", 1, "atom", ":fast"],
          ["i2", 1, "atom", ":fast"],
          ["i3", 0, "int", "1"],
          ["i4", 0, "int", "2"]
        ],
        "project_kind" => [["application"]]
      })

    assert ids(solve(inputs)["constant_argument"]) == [["App.A:mode/2", 1, ":fast", 2]]
  end

  # `run(job, opts)` hands `opts` to `step/2`, which hands it to
  # `last/2`, which ignores it: neither `run` nor `step` needs it. `keep`
  # hands its list to a function that tests it, `lib` to a library's.
  test "a parameter only handed on, down to a function that ignores it" do
    inputs =
      defs([
        {"App.A:run/2", 0},
        {"App.A:step/2", 0},
        {"App.A:last/2", 0},
        {"App.A:keep/2", 0},
        {"App.A:tests/2", 0},
        {"App.A:lib/1", 0}
      ])
      |> Map.merge(%{
        "option_handed" => [
          [fun("App.A:run/2"), 1, fun("App.A:step/2"), 1],
          [fun("App.A:step/2"), 1, fun("App.A:last/2"), 1],
          [fun("App.A:step/2"), 1, fun("App.A:step/2"), 1],
          [fun("App.A:keep/2"), 1, fun("App.A:tests/2"), 1],
          [fun("App.A:lib/1"), 0, fun("Enum:map/2"), 0]
        ],
        "param_tested" => [[fun("App.A:tests/2"), 1]],
        "project_kind" => [["application"]]
      })

    assert ids(solve(inputs)["unread_parameter"]) == [["App.A:run/2", 1], ["App.A:step/2", 1]]
  end

  # `fetch/2` reads `retries:` and `timeout:`; `a/0` gives it `timeout:`,
  # and `b/0` gives `forward/1` `timeout:`, which hands its options on.
  # No call gives `retries:`. `open/2`'s one call hands it a list the
  # code does not write; `stubbed/2`'s only call is its default
  # argument's head, which nothing calls.
  test "an option no call gives, beside one a caller up the line gives" do
    inputs =
      defs([
        {"App.B:fetch/2", 0},
        {"App.B:forward/1", 0},
        {"App.B:a/0", 1},
        {"App.B:b/0", 1},
        {"App.B:open/2", 0},
        {"App.B:stubbed/1", 0},
        {"App.B:stubbed/2", 0}
      ])
      |> Map.merge(%{
        "local_call" => [
          local("i1", "App.B:a/0", "App.B:fetch/2"),
          local("i2", "App.B:b/0", "App.B:forward/1"),
          local("i3", "App.B:forward/1", "App.B:fetch/2"),
          local("i4", "App.B:a/0", "App.B:open/2"),
          local("i5", "App.B:stubbed/1", "App.B:stubbed/2")
        ],
        "tail_call" => [["i5"]],
        "option_read" => [
          [fun("App.B:fetch/2"), 1, "retries"],
          [fun("App.B:fetch/2"), 1, "timeout"],
          [fun("App.B:open/2"), 1, "x"],
          [fun("App.B:stubbed/2"), 1, "y"]
        ],
        "option_listed" => [["i1", 1], ["i2", 0], ["i5", 1]],
        "option_given" => [
          ["i1", fun("App.B:a/0"), fun("App.B:fetch/2"), 1, "timeout"],
          ["i2", fun("App.B:b/0"), fun("App.B:forward/1"), 0, "timeout"]
        ],
        "arg_param" => [["i3", 1, 0], ["i5", 0, 0]],
        "project_kind" => [["application"]]
      })

    assert ids(solve(inputs)["unpassed_option"]) == [["App.B:fetch/2", 1, "retries"]]
  end

  # The configuration sets five keys of `:app`: `t/0` reads `:timeout`,
  # `get/1` reads the key its caller names (`:pool`), `:mode` is read at
  # compile time, `App.Repo` is the Repo's own, and `Logger.add_handlers/1`
  # reads `:logger`. `:api_url` is read by
  # nothing; `:logger`'s key is another application's.
  test "a configuration key nothing reads, beside keys read in every way" do
    inputs =
      defs([{"App.D:t/0", 1}, {"App.D:get/1", 0}, {"App.D:u/0", 1}, {"App.Repo:config/0", 1}])
      |> Map.merge(%{
        "remote_call" => [
          remote("e1", "App.D:t/0", "Application:get_env/2"),
          remote("e2", "App.D:get/1", "Application:fetch_env!/2"),
          remote("h1", "App.D:t/0", "Logger:add_handlers/1")
        ],
        "local_call" => [local("l1", "App.D:u/0", "App.D:get/1")],
        "arg_term" => [
          ["e1", 0, "atom", ":app"],
          ["e1", 1, "atom", ":timeout"],
          ["e2", 0, "atom", ":app"],
          ["l1", 0, "atom", ":pool"],
          ["h1", 0, "atom", ":app"]
        ],
        "arg_param" => [["e2", 1, 0]],
        "config_set" => [
          [":app", ":api_url", "config/config.exs", 3],
          [":app", ":timeout", "config/config.exs", 4],
          [":app", ":pool", "config/config.exs", 5],
          [":app", ":mode", "config/config.exs", 6],
          [":app", "App.Repo", "config/config.exs", 7],
          [":app", ":logger", "config/config.exs", 9],
          [":logger", ":level", "config/config.exs", 8]
        ],
        "project_app" => [[":app"]],
        "compile_env_read" => [[":app", ":mode"]],
        "project_kind" => [["application"]]
      })

    assert solve(inputs)["unread_config"] == [[":app", ":api_url", "config/config.exs", 3]]
  end

  # `best_cached(snap, goal \\ :kills)`: a call of the stub gives the
  # default, and a call of the full arity may give another value.
  test "a call through a default argument's stub gives the default" do
    base =
      defs([{"App.A:run/2", 0}, {"App.A:run/1", 0}, {"App.A:x/0", 1}, {"App.A:y/0", 1}])
      |> Map.merge(%{
        "local_call" => [
          local("stub", "App.A:run/1", "App.A:run/2"),
          local("i1", "App.A:x/0", "App.A:run/1"),
          local("i2", "App.A:y/0", "App.A:run/2")
        ],
        "tail_call" => [["stub"]],
        "arg_param" => [["stub", 0, 0]],
        "project_kind" => [["application"]]
      })

    default = ["stub", 1, "atom", ":kills"]

    # The full arity's caller gives another value: the mode is live.
    varied =
      Map.put(base, "arg_term", [
        default,
        ["i2", 1, "atom", ":xp"],
        ["i1", 0, "atom", ":a"],
        ["i2", 0, "atom", ":b"]
      ])

    assert solve(varied)["constant_argument"] == []

    # Both give `:kills`, one by the default: a constant over two sites.
    same =
      Map.put(base, "arg_term", [
        default,
        ["i2", 1, "atom", ":kills"],
        ["i1", 0, "atom", ":a"],
        ["i2", 0, "atom", ":b"]
      ])

    assert ids(solve(same)["constant_argument"]) == [["App.A:run/2", 1, ":kills", 2]]

    # The stub's caller gives the first position another value than the
    # full arity's (`recipes(data, "CookingRecipe", d)`).
    first =
      Map.put(base, "arg_term", [
        default,
        ["i2", 1, "atom", ":kills"],
        ["i1", 0, "atom", ":a"],
        ["i2", 0, "atom", ":a"]
      ])

    assert ids(solve(first)["constant_argument"]) == [
             ["App.A:run/2", 0, ":a", 2],
             ["App.A:run/2", 1, ":kills", 2]
           ]

    # An Erlang function of a clause per case calls the higher arity from
    # each (`listeners(with_tls) -> listeners(select, true, false)`): no
    # default, and each clause's value is its own call's.
    clauses =
      base
      |> Map.update!("local_call", &[local("stub2", "App.A:run/1", "App.A:run/2") | &1])
      |> Map.update!("tail_call", &[["stub2"] | &1])
      |> Map.put("arg_term", [
        default,
        ["stub2", 1, "atom", ":xp"],
        ["i2", 1, "atom", ":kills"],
        ["i1", 0, "atom", ":a"],
        ["i2", 0, "atom", ":a"]
      ])

    assert ids(solve(clauses)["constant_argument"]) == []
  end

  test "a run over no project the review could read reports nothing" do
    # An export only its module calls, and a parameter every call gives
    # one constant: each a finding where the project was read.
    inputs =
      defs([{"App.A:mode/2", 1}, {"App.A:x/0", 1}, {"App.A:y/0", 1}])
      |> Map.merge(%{
        "local_call" => [
          local("i1", "App.A:x/0", "App.A:mode/2"),
          local("i2", "App.A:y/0", "App.A:mode/2")
        ],
        "arg_term" => [["i1", 1, "atom", ":fast"], ["i2", 1, "atom", ":fast"]]
      })

    read = solve(Map.put(inputs, "project_kind", [["application"]]))
    assert ids(read["private_candidate"]) == [["App.A:mode/2", 0]]
    assert ids(read["constant_argument"]) == [["App.A:mode/2", 1, ":fast", 2]]

    unread = solve(inputs)
    assert unread["private_candidate"] == []
    assert unread["constant_argument"] == []
  end

  test "a default argument's head is no function of its own: its calls are the full arity's" do
    # `defp retry(ctx, count \\ 3, last \\ nil)`: run/1 and run/2 are the
    # heads the compiler writes, each completing run/3, which recurs
    # with other values. Two callers give run/2 `1` for the count; run/1
    # gives it the default, 3.
    inputs =
      defs([
        {"App.A:run/3", 0},
        {"App.A:run/2", 0},
        {"App.A:run/1", 0},
        {"App.A:x/0", 1},
        {"App.A:y/0", 1},
        {"App.A:z/0", 1}
      ])
      |> Map.merge(%{
        "local_call" => [
          local("stub1", "App.A:run/1", "App.A:run/3"),
          local("stub2", "App.A:run/2", "App.A:run/3"),
          local("rec", "App.A:run/3", "App.A:run/3"),
          local("i1", "App.A:x/0", "App.A:run/1"),
          local("i3", "App.A:y/0", "App.A:run/2"),
          local("i4", "App.A:z/0", "App.A:run/2")
        ],
        "tail_call" => [["stub1"], ["stub2"]],
        "arg_param" => [["stub1", 0, 0], ["stub2", 0, 0], ["stub2", 1, 1], ["rec", 0, 0]],
        "arg_term" => [
          ["stub1", 1, "int", "3"],
          ["stub1", 2, "atom", "nil"],
          ["stub2", 2, "atom", "nil"],
          ["i1", 0, "atom", ":a"],
          ["i3", 0, "atom", ":b"],
          ["i4", 0, "atom", ":c"],
          ["i3", 1, "int", "1"],
          ["i4", 1, "int", "1"]
        ],
        "project_kind" => [["application"]]
      })

    # Not run/2's `1`: the count run/3 takes is 3 from run/1 and 1 from
    # run/2's callers.
    assert solve(inputs)["constant_argument"] == []
  end

  test "a GenServer whose state no callback changes, beside one that changes it and one with a timer" do
    servers = ["App.Pure", "App.Counter", "App.Ticker"]

    inputs =
      defs(for m <- servers, f <- ["init/1", "handle_call/3"], do: {"#{m}:#{f}", 1})
      |> Map.merge(%{
        "implements_behaviour" => for(m <- servers, do: [m, "GenServer"]),
        "returned_update" => [
          [fun("App.Pure:init/1"), "*", "nil", {:any}],
          [fun("App.Counter:handle_call/3"), "*", "dynamic", {:any}]
        ],
        "remote_call" => [["t1", fun("App.Ticker:init/1"), ":timer", "send_interval", 2]],
        "project_kind" => [["application"]]
      })

    assert solve(inputs)["stateless_server"] == [["App.Pure", "call"]]
  end

  @tag :tmp_dir
  test "the sources name what they call, through aliases, imports, data and nesting", %{
    tmp_dir: dir
  } do
    File.mkdir_p!(Path.join(dir, "lib"))
    File.mkdir_p!(Path.join(dir, "test"))
    File.mkdir_p!(Path.join(dir, "config"))

    File.write!(Path.join(dir, "lib/a.ex"), """
    defmodule App.A do
      alias App.B
      alias App.{C, D}, warn: false
      alias App.B, as: Bee
      import App.D

      @at_compile B.compile_time()

      def f, do: Bee.runtime() && C.capture(&B.captured/1) && imported()
      def g(state), do: state.repo.through_value(1) && state.repo
      def piped(state, x), do: x |> state.repo.piped_through(2)
      def relation(kind), do: __MODULE__ |> apply(:"\#{kind}_relation", [])
      def h(conn), do: conn |> render("show.json") |> render(conn, :index)

      plug App.Plug, App.Policy
      import App.D, only: [only_imported: 1]

      @moduledoc "Reads `Later.thing/1` and a user's `Endpoint.broadcast/2`."
      @doc "Run `bin/app eval 'App.D.by_operator()'` to drain it, as `App.B.gone/1` did."
      def opts, do: [metrics: App.B]
      def mock, do: {App.C, [], [mocked: fn -> :ok end]}
      def badge(assigns), do: ~H"<span>{xp_text(@n)}</span>"

      defmodule Inner do
        def g, do: {App.C, :from_data, []}
      end

      alias App.C, as: Later
      defquery :facts, cache: &__MODULE__.timed_out/2
    end
    """)

    File.write!(
      Path.join(dir, "test/a_test.exs"),
      "App.B.tested()\ndoctest App.C, only: [shown: 1], except: [hidden: 0]\n"
    )

    File.write!(
      Path.join(dir, "README.md"),
      "Call `App.B.runtime/0`, not `B.retired`, `App.B.renamed/2` or `Code.compile_quoted/2`.\n"
    )

    File.write!(Path.join(dir, "CHANGELOG.md"), "Removed `App.B.retired/0`.\n")

    File.write!(
      Path.join(dir, "config/config.exs"),
      "config :app, hook: {App.D, :from_config, [1]}\n"
    )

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

    program = MapSet.new([App.A, App.A.Inner, App.B, App.C, App.Code, App.D, App.Policy])
    read = Sources.read(project, program)

    for ref <- [
          {App.B, :compile_time, "lib"},
          {App.B, :runtime, "lib"},
          {App.B, :captured, "lib"},
          {App.C, :capture, "lib"},
          {App.D, :imported, "lib"},
          {App.C, :from_data, "lib"},
          {App.D, :from_config, "lib"},
          {App.D, :only_imported, "lib"},
          {App.B, :metrics, "lib"},
          {App.C, :mocked, "lib"},
          {App.D, :by_operator, "lib"},
          {App.B, :tested, "test"}
        ],
        do: assert(ref in read.refs, "#{inspect(ref)} is named")

    assert {"README.md", App.B, :retired, nil, nil} in read.doc_refs
    assert {"README.md", App.B, :renamed, 2, nil} in read.doc_refs
    refute Enum.any?(read.doc_refs, &match?({"CHANGELOG.md", _, _, _, _}, &1))
    # Elixir's Code, not the program's App.Code.
    refute Enum.any?(read.doc_refs, &match?({_, App.Code, _, _, _}, &1))

    assert {App.C, [shown: 1], [hidden: 0]} in read.doctests
    assert {App.A, :timed_out, "lib"} in read.refs
    # A doc reads an alias written below it, and never guesses a module
    # from a suffix.
    assert {App.A, App.C, :thing, 1, nil} in read.doc_refs
    refute Enum.any?(read.doc_refs, &match?({_, _, :broadcast, _, _}, &1))

    assert {App.A, :xp_text} in read.template_calls
    assert {App.A, App.B, :gone, 1, nil} in read.doc_refs
    assert {:through_value, 1, "lib"} in read.dynamic
    # A pipe's value is the call's first argument.
    assert {:piped_through, 2, "lib"} in read.dynamic
    refute Enum.any?(read.dynamic, &match?({:repo, _, _}, &1))
    assert MapSet.new([:show, :index]) == read.rendered
    # A plug's options; a piped apply of an interpolated name, which
    # calls the module's functions it can spell.
    assert MapSet.new([App.Policy, {App.A, "^.*_relation$"}]) == read.self_applied
    assert read.unreadable == []
  end
end
