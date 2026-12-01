defmodule Argus.Graph.FunctionsTest do
  use ExUnit.Case, async: true
  use Argus.Test.Peer

  alias Argus.Graph.Extraction
  alias Argus.Test.{Files, FixtureSpread, Peer}
  alias Roux.{Blob, Input, QueryLog, Runtime, Session}

  @moduletag :tmp_dir

  # One peer for the module: a fresh VM works out every query's code
  # version before it opens a graph, seconds of CPU, and each test's
  # names and store are its own, so the peer is as fresh to each as one
  # of its own would be.
  setup_all do
    peer = Peer.start!()
    Peer.run(peer, fn -> Code.compiler_options(ignore_module_conflict: true) end)
    %{peer: peer}
  end

  setup %{tmp_dir: dir} do
    # Content traces create many small files. Remove them through the native
    # helper so ExUnit's next run does not queue each deletion on file_server.
    on_exit(fn -> Files.rm_rf!(dir) end)
    :ok
  end

  test "unrelated edits leave closure creators and bodies cached", %{peer: peer, tmp_dir: dir} do
    Peer.run(peer, fn ->
      session = open(dir)
      log = QueryLog.start(session.db)

      try do
        before = compile(1)
        after_edit = compile(2)
        set_beam(session.db, :fixture, before)
        demand(session.db, :fixture)
        QueryLog.reset(log)
        set_beam(session.db, :fixture, after_edit)
        actual = demand(session.db, :fixture)
        assert QueryLog.executions(log, :extraction_base) == [{:fixture, {:numeric, 1}}]

        assert Enum.all?(QueryLog.executions(log, :extraction_local), fn
                 {{:fixture, {:numeric, 1}}, _} -> true
                 _ -> false
               end)

        assert_same(actual, fresh(after_edit))
      after
        QueryLog.stop(log)
        Session.close(session)
      end
    end)
  end

  # The graph's rows, query by query, are the pipeline's over a whole
  # module, for every producer: over the spread every producer writes rows
  # for (`Argus.Test.FixtureSpread`, OTP's behaviours among it), the
  # fixtures whose instruction candidates handles, sockets, TLS and
  # registration pick out, and calls between servers.
  @named ~w(RpcTarget. GenStatem Handles. Sockets. Tls. ProcessRegisterer. NamedGenServer.
            NamedAgents. WhereisModule. RegistryUser. DynamicNameServer. DuplicateRegisterer.
            StaticWhereis. NamedStarts. FailureWhereisReturned.
            FailureWhereisReturnedUsed. FailureRaisingElse. FailureReturningElse.)

  test "every producer's rows through the graph are the pipeline's, over the fixtures", %{
    peer: peer,
    tmp_dir: dir
  } do
    named =
      Path.wildcard("_build/test/lib/argus_beam/ebin/Elixir.Argus.Test.Fixtures.*.beam")
      |> Enum.filter(&String.contains?(&1, Enum.map(@named, fn name -> "Fixtures." <> name end)))

    assert length(named) > 50
    # Picked here: the peer has not loaded the application whose modules
    # the spread is picked from, unless a test before this one loaded it.
    paths = Enum.uniq(named ++ FixtureSpread.beams(FixtureSpread.spread()))
    assert length(paths) > length(named) + 20

    Peer.run(peer, fn ->
      # Four sessions side by side, each over its own store and a quarter
      # of the modules: one session demands its queries one at a time.
      paths
      |> Enum.with_index()
      |> Enum.group_by(fn {_path, index} -> rem(index, 4) end, fn {path, _index} -> path end)
      |> Task.async_stream(
        fn {part, paths} ->
          session = open(Path.join(dir, "part#{part}"))

          try do
            for path <- paths do
              set_beam(session.db, path, File.read!(path))
              assert_same(demand(session.db, path), fresh(path), path)
            end
          after
            Session.close(session)
          end
        end,
        timeout: :infinity
      )
      |> Stream.run()
    end)
  end

  test "content traces reuse extraction across logical module keys without a manifest", %{
    peer: peer,
    tmp_dir: dir
  } do
    Peer.run(peer, fn ->
      beam = compile(1)
      first = open(dir)
      set_beam(first.db, :first_project, beam)
      expected = demand(first.db, :first_project)
      Session.close(first)

      second = open(dir)
      set_beam(second.db, :second_project, beam)
      events = :ets.new(:extraction_events, [:public, :bag])
      handler = {__MODULE__, make_ref()}

      :ok =
        :telemetry.attach(
          handler,
          [:argus, :graph, :extraction_compute],
          &__MODULE__.record/4,
          {events, Roux.Database.id(second.db)}
        )

      try do
        assert demand(second.db, :second_project) == expected
        assert :ets.tab2list(events) == []
      after
        :telemetry.detach(handler)
        :ets.delete(events)
        Session.close(second)
      end
    end)
  end

  test "closure additions, reordering, captures and recursion preserve fresh results", %{
    peer: peer,
    tmp_dir: dir
  } do
    Peer.run(peer, fn ->
      session = open(dir)

      variants = [
        "fn -> :erpc.call(node, mod, fun, args) end",
        "{fn x -> x end, fn -> :erpc.call(node, mod, fun, args) end}",
        "{fn -> :erpc.call(node, mod, fun, args) end, fn x -> x end}",
        "fn -> :timer.tc(fn -> :erpc.call(node, mod, fun, args) end) end",
        "fn x -> {x, args, fun, mod, node} end",
        "fn recur, n -> if n == 0, do: :erpc.call(node, mod, fun, args), else: recur.(recur, n - 1) end",
        "{node, mod, fun, args}"
      ]

      try do
        for body <- variants ++ Enum.reverse(variants) do
          [{_, beam}] =
            Code.compile_string("""
            defmodule ClosureEditFixture do
              def build(node, mod, fun, args), do: #{body}
            end
            """)

          set_beam(session.db, :closure_edit, beam)
          assert_same(demand(session.db, :closure_edit), fresh(beam))
        end
      after
        Session.close(session)
      end
    end)
  end

  # What a helper's parameter is handed is decided at its callers
  # (`Argus.Extractor.Handed`): an edit to a caller alone must extract
  # the helper again, and an edit that leaves what it is handed alone
  # must not.
  test "an edit to a caller moves the rows of the helper it hands a term", %{
    peer: peer,
    tmp_dir: dir
  } do
    Peer.run(peer, fn ->
      session = open(dir)
      log = QueryLog.start(session.db)

      source = fn callers ->
        [{_, beam}] =
          Code.compile_string("""
          defmodule HandedEditFixture do
            #{callers}
            # The guard keeps the helper a function of its own: one that
            # only forwarded to the decode would be read in each caller.
            defp decode_with(bytes, options) when is_binary(bytes),
              do: :erlang.binary_to_term(bytes, options)
          end
          """)

        beam
      end

      variants = [
        "def decode(bytes), do: decode_with(bytes, [:safe])",
        "def decode(bytes), do: decode_with(bytes, [])",
        "def decode(bytes), do: decode_with(bytes, [:safe])\n" <>
          "def other(bytes), do: decode_with(bytes, [])",
        "def decode(bytes), do: decode_with(bytes, [:safe])\n" <>
          "def other(bytes), do: decode_with(bytes, [:safe])",
        "def decode(bytes), do: decode_with(bytes, [:safe])\n" <>
          "def other(bytes), do: decode_with(String.trim(bytes), [:safe])"
      ]

      helper = {:decode_with, 2}

      try do
        rows =
          for callers <- variants ++ Enum.reverse(variants) do
            beam = source.(callers)
            QueryLog.reset(log)
            set_beam(session.db, :handed_edit, beam)
            actual = demand(session.db, :handed_edit)
            assert_same(actual, fresh(beam))

            extracted? =
              Enum.any?(QueryLog.executions(log, :extraction_local), fn
                {{:handed_edit, ^helper}, Argus.Extractors.Arguments} -> true
                _other -> false
              end)

            {callers, extracted?, helper_rows(actual[Argus.Extractors.Arguments])}
          end

        # The helper's own code never changes: its rows move with what
        # its callers hand it, and only then.
        for [{_, _, before}, {callers, extracted?, now}] <- Enum.chunk_every(rows, 2, 1, :discard) do
          assert extracted? == (before != now),
                 "after the edit to #{inspect(callers)} the helper was " <>
                   if(extracted?,
                     do: "extracted again for the same rows",
                     else: "not extracted again"
                   )
        end

        assert rows |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> length() > 1
      after
        QueryLog.stop(log)
        Session.close(session)
      end
    end)
  end

  test "a graph preparation edit invalidates content traces", %{peer: peer, tmp_dir: dir} do
    Peer.run(peer, fn ->
      session = open(dir)
      db = session.db
      set_beam(db, :fixture, compile(1))
      key = {{:fixture, {:numeric, 1}}, Argus.Extractors.Reply}
      expected = Runtime.query(db, :extraction_local, key)
      events = :ets.new(:extraction_events, [:public, :bag])
      handler = make_ref()

      :telemetry.attach(
        handler,
        [:argus, :graph, :extraction_compute],
        &__MODULE__.record/4,
        {events, Roux.Database.id(db)}
      )

      try do
        definition = Roux.Database.query_definition(db, :extraction_local)

        Roux.Database.register_query(db, :extraction_local, %{
          definition
          | code_version: "changed preparation"
        })

        assert Runtime.query(db, :extraction_local, key) == expected
        assert [{_trace}] = :ets.tab2list(events)
      after
        :telemetry.detach(handler)
        :ets.delete(events)
        Session.close(session)
      end
    end)
  end

  # The rows of the argument facts that name the helper's own call.
  defp helper_rows(facts) do
    for {relation, bytes} <- facts,
        row <- Argus.Tsv.decode(bytes),
        Enum.any?(row, &(is_binary(&1) and String.contains?(&1, "decode_with/2#"))),
        into: MapSet.new(),
        do: {relation, row}
  end

  @doc false
  def record(_, _, %{database: db, name: name}, {events, db}),
    do: :ets.insert(events, {name})

  def record(_, _, _, _), do: :ok

  defp open(dir) do
    opts = [
      modules: Argus.Graph.modules(),
      blob: Path.join(dir, "store")
    ]

    Session.open(opts)
  end

  defp compile(number) do
    [{_, beam}] =
      Code.compile_string("""
      defmodule FunctionQueryFixture do
        def first(table), do: fn key -> :ets.lookup(table, key) end
        def second(table), do: fn key -> :ets.delete(table, key) end
        def rpc(node, mod, fun, args), do: :timer.tc(fn -> :erpc.call(node, mod, fun, args) end)
        def numeric(x), do: x + #{number}
      end
      """)

    beam
  end

  defp set_beam(db, key, bytes),
    do: Input.set(db, :beam, key, %{data: bytes, hash: Blob.digest(bytes)})

  defp demand(db, key) do
    Map.new(Extraction.extractors(), fn producer ->
      {:ok, rows} = Runtime.query(db, :extraction_producer, {key, producer})
      {producer, rows}
    end)
  end

  # A producer run as the graph runs it: a value it hands written as its
  # id, and its constructor's given row among the producer's own.
  defp fresh(beam) do
    # The graph extracts a module as the analyses read it.
    {:ok, extraction} =
      Argus.Pipeline.extract_module(beam,
        producers: Extraction.extractors(),
        trace_imprecision: true,
        inline_helpers: true
      )

    extraction.facts
  end

  defp assert_same(actual, expected, message \\ "the graph's rows differ from the pipeline's") do
    sets = fn rows ->
      Map.new(rows, fn {producer, facts} ->
        {producer,
         Map.new(facts, fn {relation, bytes} ->
           {relation, bytes |> Argus.Tsv.decode() |> MapSet.new()}
         end)}
      end)
    end

    assert sets.(actual) == sets.(expected), message
  end
end
