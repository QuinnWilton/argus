defmodule Argus.FlowLogTest.Named do
  @moduledoc "The name and arity of each function, for the query graph's test."
  use Herbrand.Rules

  include Argus.Rules.Base
  relation named(name: symbol, arity: number)
  rule named(n, a), do: function_def(name: n, arity: a)
  output named
end

defmodule Argus.FlowLogTest.Paths do
  @moduledoc "A program written as a rule module: the paths over `edge`."
  use Herbrand.Rules

  relation edge(from: symbol, to: symbol), mode: :mutable
  input edge
  relation path(from: symbol, to: symbol)
  output path

  rule path(a, b), do: edge(a, b)

  rule path(a, c) do
    path(a, b)
    edge(b, c)
  end
end

defmodule Argus.FlowLogTest.Chain do
  @moduledoc """
  A recursion that does not end: each round builds one value more of a
  type with a `limit:`, so the solve stops at the limit, and the stop is
  read from what the engine wrote as it stopped.
  """
  use Herbrand.Rules

  type chain :: stop() | link(next: chain), limit: 6

  relation seed(site: symbol), mode: :mutable
  input seed
  relation grown(site: symbol, chain: chain)
  output grown

  rule grown(s, {:stop}), do: seed(s)
  rule grown(s, {:link, c}), do: grown(s, c)
end

defmodule Argus.FlowLogTest.Trails do
  @moduledoc """
  A program that holds values of a type with a `limit:`: the trail to
  each node of `edge` from `a`, built by the recursion that walks, and
  each node as a `mark`, built below it.
  """
  use Herbrand.Rules

  type trail :: start() | via(node: symbol, rest: trail), limit: 3
  type mark :: seen(node: symbol) | twice(mark: mark), limit: 3

  relation edge(from: symbol, to: symbol), mode: :mutable
  input edge
  relation walk(node: symbol, trail: trail)
  output walk
  relation marked(mark: mark)
  output marked

  rule walk("a", {:start}), do: edge("a", _)

  rule walk(b, {:via, b, t}) do
    walk(a, t)
    edge(a, b)
  end

  rule marked({:seen, b}), do: edge(_, b)
end

defmodule Argus.FlowLogTest do
  @moduledoc """
  argus's FlowLog engines on a small program of their own: what the tool
  says of a program, a one-shot solve, and an engine kept between
  commits — its deltas, how it refuses what it cannot apply, and that its
  OS process never outlives the port that owns it. An engine kept between
  commits is checked twice: the generic engine, and the program's
  compiled engine.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties
  @moduletag :flowlog
  # The engine for the program below is built once per version of argus's
  # toolchain; the first build compiles it.
  @moduletag timeout: 900_000

  alias Argus.FlowLog
  alias Argus.FlowLog.Engine
  alias Argus.FlowLog.Solve
  alias Roux.Blob

  @program """
  .decl edge(x: symbol, y: symbol) mutable
  .input edge
  .decl blocked(x: symbol) mutable
  .input blocked
  .decl weight(x: symbol, w: number) mutable
  .input weight

  .decl reach(x: symbol, y: symbol)
  reach(x, y) :- edge(x, y).
  reach(x, z) :- reach(x, y), edge(y, z).
  .output reach

  .decl open(x: symbol, y: symbol)
  open(x, y) :- reach(x, y), !blocked(y).
  .output open

  .decl heaviest(x: symbol, w: max<number>)
  heaviest(x, w) :- weight(x, w).
  .output heaviest

  .decl hops(x: symbol, y: symbol, d: min<number>)
  hops(x, y, 1) :- edge(x, y).
  hops(x, z, d + 1) :- hops(x, y, d), edge(y, z).
  .output hops

  .decl fanout(x: symbol, n: number)
  fanout(x, n) :- blocked(x), n = count : edge(x, y).
  .output fanout

  .decl edge_count(n: number)
  edge_count(n) :- n = count : edge(x, y).
  .output edge_count

  .decl source(x: symbol)
  source(x) :- edge(x, _).
  .output source(filename="source.facts")
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "argus_flowlog_test_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    path = Path.join(dir, "graph.dl")
    File.write!(path, @program)
    {:ok, %{kind: :generic} = built} = FlowLog.engine(path, engine: :generic, progress: false)
    # The same program's compiled engine, run in place of the generic one.
    {:ok, %{kind: :compiled} = compiled} =
      FlowLog.engine(path, engine: :compiled, progress: false)

    on_exit(fn -> File.rm_rf!(dir) end)
    %{program: path, built: built, engines: %{generic: built, compiled: compiled}}
  end

  defp facts!(dir, relations) do
    File.mkdir_p!(dir)

    for {name, rows} <- relations do
      File.write!(Path.join(dir, "#{name}.facts"), Argus.Tsv.encode(rows))
    end

    dir
  end

  defp start!(built) do
    {:ok, engine} =
      Engine.start_link(
        executable: built.executable,
        args: built.args,
        digest: built.digest,
        workers: 2
      )

    on_exit(fn -> Engine.stop(engine) end)
    engine
  end

  defp read!(dir, file), do: dir |> Path.join(file) |> File.read!() |> FlowLog.decode_output()

  # A program that holds reach to six rows. reach's first rule is a
  # stratum of its own, which the loop unions in as its seed: its rows are
  # reach's once, not twice.
  defp limited!(dir) do
    path = Path.join(dir, "limited.dl")

    File.write!(path, """
    .decl edge(x: symbol, y: symbol) mutable
    .input edge
    .decl reach(x: symbol, y: symbol)
    reach(x, y) :- edge(x, y).
    reach(x, z) :- reach(x, y), edge(y, z).
    .output reach
    .limitsize reach(n=6)
    """)

    path
  end

  # The edges of a chain of `n` nodes, n1 to n<n>.
  defp chain(n), do: for(i <- 1..(n - 1), do: ["n#{i}", "n#{i + 1}"])

  describe "the tool" do
    test "lists what a program reads and writes, after pruning", %{program: program} do
      assert {:ok, manifest} = FlowLog.manifest(program)
      assert Enum.map(manifest.inputs, & &1.name) |> Enum.sort() == ~w(blocked edge weight)

      assert %{name: "weight", file: "weight.facts", columns: ["symbol", "number"]} in manifest.inputs

      assert Enum.map(manifest.outputs, & &1.file) |> Enum.sort() ==
               ~w(edge_count.csv fanout.csv heaviest.csv hops.csv open.csv reach.csv source.facts)

      assert %{name: "reach", columns: [%{"name" => "x", "type" => _} | _]} =
               Enum.find(manifest.relations, &(&1.name == "reach"))
    end

    @tag :tmp_dir
    test "a program that does not compile is FlowLog's diagnostic", %{tmp_dir: tmp} do
      path = Path.join(tmp, "broken.dl")

      File.write!(
        path,
        ".decl a(x: symbol) mutable\n.input a\n.decl b(x: symbol)\nb(x) :- a(x, y).\n.output b\n"
      )

      assert {:error, {:flowlog_program, ^path, diagnostic}} = FlowLog.manifest(path)
      assert diagnostic =~ "error"
      assert diagnostic =~ "broken.dl"
    end

    @tag :tmp_dir
    test "an input not declared mutable is refused, saying why", %{tmp_dir: tmp} do
      path = Path.join(tmp, "static.dl")

      File.write!(
        path,
        ".decl a(x: symbol)\n.input a\n.decl b(x: symbol)\nb(x) :- a(x).\n.output b\n"
      )

      assert {:error, {:flowlog_program, ^path, diagnostic}} = FlowLog.manifest(path)
      assert diagnostic =~ "input relation `a` must be declared `mutable`"
    end

    @tag :tmp_dir
    test "a program that reads no input is refused", %{tmp_dir: tmp} do
      path = Path.join(tmp, "constant.dl")
      File.write!(path, ".decl out(x: symbol)\nout(\"a\").\n.output out\n")

      assert {:error, {:flowlog_program, ^path, diagnostic}} = FlowLog.manifest(path)
      assert diagnostic =~ "reads no input relation"
    end

    test "prints its manifest on stdout and nothing on stderr", %{program: program} do
      {:ok, toolchain} = FlowLog.toolchain(progress: false)

      log =
        Path.join(System.tmp_dir!(), "argus_tool_stderr_#{System.unique_integer([:positive])}")

      {_out, 0} =
        System.cmd("/bin/sh", [
          "-c",
          ~s("$0" inspect "$1" 2>"$2"),
          Argus.FlowLog.Toolchain.tool(toolchain),
          program,
          log
        ])

      assert File.read!(log) == ""
      File.rm!(log)
    end

    @tag :tmp_dir
    test "a negation inside its own recursion is refused, naming the relation",
         %{tmp_dir: tmp} do
      path = Path.join(tmp, "unstratified.dl")

      # With no meaning to settle on, this ran until it was killed.
      File.write!(path, """
      .decl i(x: number) mutable
      .input i
      .decl p(x: number)
      p(x) :- i(x), !p(x).
      .output p
      """)

      assert {:error, {:flowlog_program, ^path, diagnostic}} = FlowLog.manifest(path)
      assert diagnostic =~ "rule negates `p`, which its own recursion derives"
    end

    @tag :tmp_dir
    test "an output column argus cannot exchange is refused", %{tmp_dir: tmp} do
      path = Path.join(tmp, "tuple.dl")

      File.write!(path, """
      .type P = (a: symbol, b: symbol)
      .decl a(x: symbol) mutable
      .input a
      .decl b(p: P)
      b(p) :- a(x), p = (x, x).
      .output b
      """)

      assert {:error, {:flowlog_program, ^path, diagnostic}} = FlowLog.manifest(path)
      assert diagnostic =~ "argus exchanges only symbols and numbers"
    end
  end

  describe "run/3" do
    @describetag :tmp_dir

    test "solves a facts directory, every .csv output sorted", %{program: program, tmp_dir: tmp} do
      facts =
        facts!(Path.join(tmp, "facts"),
          edge: [["b", "c"], ["a", "b"]],
          blocked: [["c"]],
          weight: [["a", "3"], ["a", "7"], ["b", "1"]]
        )

      out = Path.join(tmp, "out")
      File.mkdir_p!(out)

      assert {:ok, results} = FlowLog.run(facts, program, output_dir: out)

      assert results == %{
               "reach" => [["a", "b"], ["a", "c"], ["b", "c"]],
               "open" => [["a", "b"]],
               "heaviest" => [["a", "7"], ["b", "1"]],
               "hops" => [["a", "b", "1"], ["a", "c", "2"], ["b", "c", "1"]],
               "fanout" => [["c", "0"]],
               "edge_count" => [["2"]]
             }

      # A `.facts` output is a file for another program to read, not a result.
      assert read!(out, "source.facts") == [["a"], ["b"]]
    end

    test "a profiled solve names what its arrangements hold and its operators took",
         %{program: program, tmp_dir: tmp} do
      facts =
        facts!(Path.join(tmp, "facts"),
          edge: [["a", "b"], ["b", "c"], ["c", "d"]],
          blocked: [["d"]],
          weight: [["a", "1"]]
        )

      report = Path.join(tmp, "profile.json")
      assert {:ok, %{"reach" => reach}} = FlowLog.run(facts, program, profile: report)
      assert length(reach) == 6

      profile = report |> File.read!() |> :json.decode()
      names = Enum.map(profile["arrangements"], & &1["name"])

      # The relation the loop derives, its derivations, and an arrangement
      # of the input it joins, keyed by its first column.
      assert "reach" in names
      assert "Derivations of reach" in names
      assert Enum.any?(names, &String.starts_with?(&1, "Arrange σ(edge by 0)"))
      # Six reach rows, each derived once or more.
      assert %{"updates" => 6} = Enum.find(profile["arrangements"], &(&1["name"] == "reach"))
      assert profile["arranged"] == Enum.sum(Enum.map(profile["arrangements"], & &1["updates"]))
      assert [%{"name" => _, "seconds" => seconds} | _] = profile["operators"]
      assert is_float(seconds)
    end

    test "a relation held to a number of rows stops the solve as it grows past them, " <>
           "alike on either engine",
         %{tmp_dir: tmp} do
      limited = limited!(tmp)

      # A chain of twenty: 190 pairs reach each other, far past six.
      long = facts!(Path.join(tmp, "long"), edge: chain(20))
      # A chain of four: six pairs, as many as reach may hold.
      four = facts!(Path.join(tmp, "four"), edge: chain(4))
      reach = [["n1", "n2"], ["n1", "n3"], ["n1", "n4"], ["n2", "n3"], ["n2", "n4"], ["n3", "n4"]]

      for engine <- [:generic, :compiled] do
        assert {:error, {:limitsize, "reach", rows, 6}} =
                 FlowLog.run(long, limited, engine: engine),
               "#{engine}"

        assert rows > 6, "#{engine}"

        # At its limit, the program solves as any other.
        assert {:ok, %{"reach" => ^reach}} = FlowLog.run(four, limited, engine: engine),
               "#{engine}"
      end

      assert FlowLog.describe_error({:limitsize, "reach", 7, 6}) ==
               "reach outgrew its limit of 6 rows (.limitsize), holding 7"

      # Whichever engine `:auto` runs it in.
      assert {:error, {:limitsize, "reach", _, 6}} = FlowLog.run(long, limited)
      assert {:ok, %{"reach" => ^reach}} = FlowLog.run(four, limited)
    end

    test "a solve that passes a type's `limit:` names the type, not the relation that counts",
         %{tmp_dir: tmp} do
      {:ok, trails} = FlowLog.write(__MODULE__.Trails, Path.join(tmp, "trails.dl"))
      {:ok, plan} = FlowLog.Values.read(trails)

      # A chain of three: the trails to n1, n2 and n3, and two marks.
      short = facts!(Path.join(tmp, "short"), edge: [["a", "n2"], ["n2", "n3"]])
      assert {:ok, %{"walk" => [_, _, _]}} = FlowLog.run(short, trails, engine: :generic)

      # Past it in the recursion that builds a trail, counted as it grows.
      long = facts!(Path.join(tmp, "long"), edge: [["a", "n2"] | chain(8)])

      assert {:error, {:value_limit, "trail", rows, 3} = reason} =
               FlowLog.run(long, trails, engine: :generic)

      assert rows > 3
      refute FlowLog.describe_error(reason) =~ "__"

      assert FlowLog.describe_error({:value_limit, "trail", 4, 3}) ==
               "the solve holds more values of the type `trail` than its `limit:` of 3, " <>
                 "holding 4"

      # Past it in what is built below any recursion, counted whole.
      wide = facts!(Path.join(tmp, "wide"), edge: for(i <- 1..6, do: ["z", "m#{i}"]))

      assert {:error, {:value_limit, "mark", _, 3}} =
               FlowLog.run(wide, trails, engine: :generic)

      # The plan names each relation the engine may stop at; a relation's
      # own limit is the relation's.
      assert plan.limited |> Map.values() |> Enum.sort() |> Enum.dedup() == ~w(mark trail)
      own = {:limitsize, "walk", 7, 6}
      assert FlowLog.Values.stopped(plan, own) == own
    end

    test "a solve a limit stops answers the collision that made it, read from the stop",
         %{tmp_dir: tmp} do
      alias Herbrand.Test.LimitCases

      for name <- LimitCases.names() do
        program = LimitCases.program(name)
        dir = Path.join(tmp, "#{name}")

        solve = fn values, rows ->
          {:ok, prepared} =
            Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(program), values: values)

          {:ok, files} = Herbrand.FlowLog.inputs(prepared, rows)
          facts = Path.join(dir, "facts-#{System.unique_integer([:positive])}")
          File.mkdir_p!(facts)

          for {file, rows} <- files,
              do: File.write!(Path.join(facts, file), Argus.Tsv.encode(rows))

          {:ok, path} = FlowLog.write(program, Path.join(facts, "program.dl"), values: values)
          FlowLog.run(facts, path, engine: :generic)
        end

        # At ids of a few bits two values share one, and the rows they
        # make pass the limit: the stop is theirs.
        values = LimitCases.values(name)
        type = LimitCases.collides(name)

        assert {:error, {:value_collision, ^type, {_salt, _bits}}} =
                 solve.(values, LimitCases.rows(name)),
               "#{name}"

        # At 64 bits the same rows are within the limit, and rows past
        # it stop the solve at the limit the definition passes.
        assert {:ok, _rows} = solve.([], LimitCases.rows(name)), "#{name}"

        assert {:error, limit} = solve.([], LimitCases.past(name)), "#{name}"

        case LimitCases.passed(name) do
          {:bound, bounded} -> assert {:value_limit, ^bounded, _, _} = limit
          {:limit, %{relation: own, limit: rows}} -> assert {:limitsize, ^own, _, ^rows} = limit
        end
      end
    end

    test "an engine a limit stopped publishes what it derived and refuses every later commit, " <>
           "alike on either engine",
         %{tmp_dir: tmp} do
      limited = limited!(tmp)
      long = facts!(Path.join(tmp, "long"), edge: chain(20))
      four = facts!(Path.join(tmp, "four"), edge: chain(4))

      # Every pair of the chain that reaches: the fixpoint the engine
      # was stopped short of.
      fixpoint = for i <- 1..20, j <- 1..20, i < j, into: MapSet.new(), do: ["n#{i}", "n#{j}"]

      stops =
        for kind <- [:generic, :compiled] do
          {:ok, %{kind: ^kind} = built} = FlowLog.engine(limited, engine: kind, progress: false)
          engine = start!(built)
          out = Path.join(tmp, "out-#{kind}")
          File.mkdir_p!(out)

          assert {:stopped, %{relation: "reach", limit: 6} = stop} =
                   Engine.commit(
                     engine,
                     out,
                     %{"edge" => Path.join(long, "edge.facts")},
                     %{},
                     60_000
                   ),
                 "#{kind}"

          assert Engine.limit(stop) == {:limitsize, "reach", stop.rows, 6}
          assert stop.rows > 6, "#{kind}"

          # The loop that derives `reach` was cut at a round: what it
          # held is written, rows of the fixpoint and no others, the rows
          # that passed the limit among them.
          assert stop.standing == %{"reach.csv" => :prefix}, "#{kind}"
          assert stop.written == ["reach.csv"], "#{kind}"
          assert File.ls!(out) == ["reach.csv"], "#{kind}"

          published = out |> Path.join("reach.csv") |> File.read!() |> FlowLog.decode_output()
          assert stop.sizes == %{"reach.csv" => length(published)}, "#{kind}"
          assert length(published) >= stop.rows, "#{kind}"
          assert MapSet.subset?(MapSet.new(published), fixpoint), "#{kind}"
          assert length(published) < MapSet.size(fixpoint), "#{kind}"

          # The stopped commit loaded nothing, and the engine holds the
          # fixpoint of no input: it takes no other commit, and writes
          # nothing more.
          assert {:error, {:flowlog_error, "poisoned", message}} =
                   Engine.commit(
                     engine,
                     out,
                     %{"edge" => Path.join(four, "edge.facts")},
                     %{},
                     60_000
                   ),
                 "#{kind}"

          assert message =~ "reach outgrew its limit of 6 rows", "#{kind}"
          assert File.ls!(out) == ["reach.csv"], "#{kind}"
          stop.rows
        end

      # A limit is tested against the rows a relation holds at a round,
      # which is the program's and no engine's.
      assert [rows, rows] = stops
    end

    test "a missing input file is an error, never an empty relation", %{
      program: program,
      tmp_dir: tmp
    } do
      facts = facts!(Path.join(tmp, "facts"), edge: [["a", "b"]], weight: [])

      assert {:error, %Argus.MissingRelationError{relation: "blocked"}} =
               FlowLog.run(facts, program)
    end

    test "empty symbol columns survive at either edge of a row", %{program: program, tmp_dir: tmp} do
      facts =
        facts!(Path.join(tmp, "facts"), edge: [["", "b"], ["b", ""]], blocked: [], weight: [])

      assert {:ok, %{"reach" => reach}} = FlowLog.run(facts, program)
      assert reach == [["", ""], ["", "b"], ["b", ""], ["b", "b"]]
    end

    test "escaped tabs and newlines travel through untouched", %{program: program, tmp_dir: tmp} do
      facts = facts!(Path.join(tmp, "facts"), edge: [["a\tb", "c\nd"]], blocked: [], weight: [])

      assert {:ok, %{"reach" => [["a\tb", "c\nd"]]}} = FlowLog.run(facts, program)
    end

    # A rule sees a value as the text it is, as a string literal in the
    # program holds it: an engine undoes argus's escapes as it reads a
    # row, and escapes each symbol as it writes one. One written raw would
    # split its row into one column more than the relation has.
    test "both engines read and write a symbol's tabs, newlines and backslashes as its text",
         %{tmp_dir: tmp} do
      program = Path.join(tmp, "text.dl")

      File.write!(program, ~S"""
      .decl name(x: symbol) mutable
      .input name

      .decl same(x: symbol)
      same(x) :- name(x).
      .output same

      .decl literal(x: symbol, y: symbol)
      literal(x, "lit\teral\n\\") :- name(x).
      .output literal

      .decl matched(x: symbol)
      matched(x) :- name(x), x = "in\tput\n\\".
      .output matched

      .decl joined(y: symbol)
      joined(y) :- name(x), y = cat(x, cat("|\t|", x)).
      .output joined

      .decl measured(n: number, c: symbol)
      measured(n, c) :- name(x), x = "in\tput\n\\", n = strlen(x), c = substr(x, 2, 1).
      .output measured
      """)

      value = "in\tput\n\\"
      # Bytes that are not text, and a character an engine holds one as.
      odd = "a" <> <<0xFF>> <> "\u{10FF80}\\xFF"
      facts = facts!(Path.join(tmp, "facts"), name: [[value], [odd], ["plain"]])
      literal = "lit\teral\n\\"

      for engine <- [:generic, :compiled] do
        out = Path.join(tmp, "out_#{engine}")
        File.mkdir_p!(out)
        assert {:ok, results} = FlowLog.run(facts, program, engine: engine, output_dir: out)

        assert results == %{
                 "same" => Enum.sort([[value], [odd], ["plain"]]),
                 "literal" => Enum.sort([[value, literal], [odd, literal], ["plain", literal]]),
                 "matched" => [[value]],
                 "joined" =>
                   Enum.sort([
                     [value <> "|\t|" <> value],
                     [odd <> "|\t|" <> odd],
                     ["plain|\t|plain"]
                   ]),
                 "measured" => [["8", "\t"]]
               },
               "#{engine}"

        # Every row of the file is one line of two columns.
        lines = out |> Path.join("literal.csv") |> File.read!() |> String.split("\n", trim: true)
        assert length(lines) == 3, "#{engine}"
        for line <- lines, do: assert(length(String.split(line, "\t")) == 2, "#{engine}: #{line}")
      end
    end

    test "both engines divide only on the rows a negation or an atom's constant keeps, and " <>
           "merge a string lattice by its text",
         %{tmp_dir: tmp} do
      guarded = Path.join(tmp, "guarded.dl")

      File.write!(guarded, """
      .decl weight(x: symbol, w: number) mutable
      .input weight
      .decl blocked(x: symbol) mutable
      .input blocked

      .decl share(x: symbol, s: number)
      share(x, 100 / w) :- weight(x, w), !blocked(x).
      .output share

      .decl heavy(w: number)
      heavy(w) :- weight("div", w), 100 / w > 1.
      .output heavy

      .decl first(w: number, x: min<symbol>)
      first(w, x) :- weight(x, w).
      .output first
      """)

      # "zero" weighs 0: blocked, and not "div", so neither rule divides
      # by it. "b" is read before "a", so a lattice merging by when a
      # string was first seen would keep "b".
      facts =
        facts!(Path.join(tmp, "facts"),
          weight: [["b", "1"], ["a", "1"], ["div", "50"], ["zero", "0"]],
          blocked: [["zero"]]
        )

      for engine <- [:generic, :compiled] do
        assert {:ok, results} = FlowLog.run(facts, guarded, engine: engine), "#{engine}"

        assert results == %{
                 "share" => [["a", "100"], ["b", "100"], ["div", "2"]],
                 "heavy" => [["50"]],
                 "first" => [["0", "zero"], ["1", "a"], ["50", "div"]]
               },
               "#{engine}"
      end
    end

    test "both engines derive no row from a partial function outside its domain, " <>
           "whichever conjunct comes first",
         %{tmp_dir: tmp} do
      partial = Path.join(tmp, "partial.dl")

      File.write!(partial, """
      .decl pair(a: number, b: number) mutable
      .input pair
      .decl text(s: symbol, start: number, len: number) mutable
      .input text

      .decl quotient(a: number, b: number, q: number)
      quotient(a, b, a / b) :- pair(a, b).
      .output quotient

      .decl remainder(a: number, b: number, r: number)
      remainder(a, b, a % b) :- pair(a, b).
      .output remainder

      .decl above(a: number, b: number)
      above(a, b) :- a / b > 1, pair(a, b).
      .output above

      .decl uneven(a: number, b: number)
      uneven(a, b) :- pair(a, b), a % b != 0.
      .output uneven

      .decl total(t: number)
      total(t) :- t = sum q : { pair(a, b), q = a / b }.
      .output total

      .decl number(s: symbol, n: number)
      number(s, to_number(s)) :- text(s, _, _).
      .output number

      .decl slice(s: symbol, start: number, len: number, t: symbol)
      slice(s, start, len, substr(s, start, len)) :- text(s, start, len).
      .output slice
      """)

      # `7 / 0` and `7 % 0` have no value, so no rule derives a row from
      # that pair, not even `uneven`'s `!=`. `to_number` reads only what
      # parses as an int32: not letters, a leading space, or 2^31.
      # `substr` takes a start from 0 to the text's length and a length
      # that is not negative; a length past the end takes the rest.
      facts =
        facts!(Path.join(tmp, "facts"),
          pair: [["6", "2"], ["7", "0"], ["-7", "2"], ["0", "3"], ["8", "4"]],
          text: [
            ["42", "0", "1"],
            ["x", "0", "1"],
            [" 42", "0", "1"],
            ["2147483648", "0", "1"],
            ["-5", "0", "1"],
            ["hello", "1", "3"],
            ["hello", "5", "0"],
            ["hello", "6", "0"],
            ["hello", "-1", "2"],
            ["hello", "0", "-1"],
            ["hello", "2", "10"]
          ]
        )

      for engine <- [:generic, :compiled] do
        assert {:ok, results} = FlowLog.run(facts, partial, engine: engine), "#{engine}"

        assert results == %{
                 "quotient" => [
                   ["-7", "2", "-3"],
                   ["0", "3", "0"],
                   ["6", "2", "3"],
                   ["8", "4", "2"]
                 ],
                 "remainder" => [
                   ["-7", "2", "-1"],
                   ["0", "3", "0"],
                   ["6", "2", "0"],
                   ["8", "4", "0"]
                 ],
                 "above" => [["6", "2"], ["8", "4"]],
                 "uneven" => [["-7", "2"]],
                 "total" => [["2"]],
                 "number" => [["-5", "-5"], ["42", "42"]],
                 "slice" => [
                   [" 42", "0", "1", " "],
                   ["-5", "0", "1", "-"],
                   ["2147483648", "0", "1", "2"],
                   ["42", "0", "1", "4"],
                   ["hello", "1", "3", "ell"],
                   ["hello", "2", "10", "llo"],
                   ["hello", "5", "0", ""],
                   ["x", "0", "1", "x"]
                 ]
               },
               "#{engine}"
      end
    end
  end

  describe "solve/3" do
    @inputs %{
      "edge" => [["b", "c"], ["a", "b"]],
      "blocked" => [["c"]],
      "weight" => [["a", 3], ["a", 7], ["b", 1]]
    }

    defp written(limit \\ nil) do
      limit = if limit, do: ".limitsize reach(n=#{limit})\n", else: ""
      Herbrand.Dl.Parser.parse_string!(@program <> limit).program
    end

    test "answers the program's rows as the reference engine does, typed, a .facts output too" do
      assert {:ok, rows} = answer = FlowLog.solve(written(), @inputs, engine: :generic)

      assert rows["hops"] == [["a", "b", 1], ["a", "c", 2], ["b", "c", 1]]
      assert rows["source"] == [["a"], ["b"]]
      assert answer == Herbrand.Reference.solve(Herbrand.Test.Answers.check!(written()), @inputs)
    end

    @tag :tmp_dir
    test "takes a facts directory, and a program prepared already", %{tmp_dir: tmp} do
      facts =
        facts!(Path.join(tmp, "facts"),
          edge: [["b", "c"], ["a", "b"]],
          blocked: [["c"]],
          weight: [["a", "3"], ["a", "7"], ["b", "1"]]
        )

      {:ok, prepared} = Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(written()))
      expected = Herbrand.Reference.solve(Herbrand.Test.Answers.check!(written()), @inputs)

      assert FlowLog.solve(written(), {:facts, facts}, engine: :generic) == expected
      assert FlowLog.solve(prepared, {:facts, facts}, engine: :generic) == expected
      assert FlowLog.solve(prepared, @inputs, engine: :generic) == expected
    end

    @tag :tmp_dir
    test "takes a rule module, which is the program linked from it", %{tmp_dir: tmp} do
      inputs = %{"edge" => [["a", "b"], ["b", "c"]]}
      linked = Herbrand.Link.link!(__MODULE__.Paths)

      assert {:ok, %{"path" => [["a", "b"], ["a", "c"], ["b", "c"]]}} =
               answer = FlowLog.solve(__MODULE__.Paths, inputs, engine: :generic)

      assert answer == Herbrand.Reference.solve(Herbrand.Test.Answers.check!(linked), inputs)

      # Written, it is the file `write/3` writes of the linked program.
      assert {:ok, path} = FlowLog.write(__MODULE__.Paths, Path.join(tmp, "paths.dl"))
      assert {:ok, other} = FlowLog.write(linked, Path.join(tmp, "linked.dl"))
      assert File.read!(path) == File.read!(other)

      facts = facts!(Path.join(tmp, "facts"), edge: [["a", "b"], ["b", "c"]])

      assert FlowLog.run(facts, path, engine: :generic) ==
               {:ok, %{"path" => [["a", "b"], ["a", "c"], ["b", "c"]]}}
    end

    test "answers a limit as the reference engine does, with the rows the relation held" do
      assert {:limit, %{relation: "reach", limit: 2, rows: rows}} =
               FlowLog.solve(written(2), @inputs, engine: :generic)

      assert rows > 2

      # A limit is tested against the rows a relation holds at a round,
      # which is the reference engine's test too: the count is the
      # program's, and the two agree on it.
      assert Herbrand.Reference.solve(Herbrand.Test.Answers.check!(written(2)), @inputs) ==
               {:limit, %{relation: "reach", limit: 2, rows: rows}}
    end

    test "answers a bound and a collision as answers, not errors" do
      walk = Herbrand.Link.link!(Herbrand.Conformance.Bounds.Walk)
      edges = for i <- 1..4, do: ["n#{i}", "n#{i + 1}"]

      assert FlowLog.solve(walk, %{"n" => [], "edge" => edges}, engine: :generic) ==
               {:bound, "names"}

      # With eight bits of id, all of them the length's, every list of a
      # length shares its id.
      one = %{"n" => [], "edge" => [["n1", "n2"], ["n2", "n3"], ["n3", "n4"]]}

      assert FlowLog.solve(walk, one, engine: :generic, values: [bits: 8]) ==
               {:collision, "names"}
    end

    @tag :tmp_dir
    test "an input with no file is the error it is to run/3", %{tmp_dir: tmp} do
      facts = facts!(Path.join(tmp, "facts"), edge: [], blocked: [])

      assert {:error, %Argus.MissingRelationError{relation: "weight", reason: :enoent}} =
               FlowLog.solve(written(), {:facts, facts}, engine: :generic)
    end

    # What the engines this process starts did: how many started, and
    # how many commits they answered. A handler runs in the engine's own
    # process, whose parent is whoever started it, so the engines of
    # tests running beside this one are not counted.
    defp counting(solve) do
      counts = :counters.new(2, [])
      id = {__MODULE__, make_ref()}
      events = [[:argus, :flowlog, :engine, :start], [:argus, :flowlog, :engine, :commit]]
      :telemetry.attach_many(id, events, &__MODULE__.count/4, {self(), counts})

      try do
        {solve.(), %{engines: :counters.get(counts, 1), commits: :counters.get(counts, 2)}}
      after
        :telemetry.detach(id)
      end
    end

    @doc false
    def count([:argus, :flowlog, :engine, event], _measurements, _metadata, {owner, counts}) do
      if match?([^owner | _], Process.get(:"$ancestors")) do
        :counters.add(counts, if(event == :start, do: 1, else: 2), 1)
      end
    end

    defp limited_chain(limit) do
      linked = Herbrand.Link.link!(__MODULE__.Chain)

      statements =
        Enum.map(linked.statements, fn
          %Herbrand.IR.TypeDecl{name: "chain"} = type -> %{type | limit: limit}
          other -> other
        end)

      %{linked | statements: statements}
    end

    test "a stop is read from the one solve, however deep the limit" do
      inputs = %{"seed" => [["a"]]}

      for limit <- [6, 60] do
        program = limited_chain(limit)

        assert Herbrand.Reference.solve(Herbrand.Test.Answers.check!(program), inputs) ==
                 {:bound, "chain"}

        {answer, counted} = counting(fn -> FlowLog.solve(program, inputs, engine: :generic) end)

        # The engine wrote its collisions as it stopped, and there were
        # none: the bound is the definition's, and nothing is solved
        # again to say so. A stopped commit is not one the engine
        # answered as done.
        assert answer == {:bound, "chain"}
        assert counted == %{engines: 1, commits: 0}
      end
    end

    test "a stop two values under one id made is the collision, from the same solve" do
      alias Herbrand.Test.LimitCases

      for name <- LimitCases.names() do
        program = LimitCases.program(name)
        values = LimitCases.values(name)

        {answer, counted} =
          counting(fn ->
            FlowLog.solve(program, LimitCases.rows(name), engine: :generic, values: values)
          end)

        assert answer == {:collision, LimitCases.collides(name)}, "#{name}"
        assert counted.engines == 1, "#{name}"
      end
    end

    test "a call with no time left solves nothing" do
      {answer, counted} =
        counting(fn ->
          FlowLog.solve(__MODULE__.Chain, %{"seed" => [["a"]]}, engine: :generic, timeout: 0)
        end)

      assert answer == {:error, :flowlog_timeout}
      assert counted == %{engines: 0, commits: 0}
    end
  end

  describe "numbers" do
    @describetag :tmp_dir

    # Every numeric type FlowLog has, at its edges: the least and greatest
    # of each width, an unsigned value past 2^63, and floats with a
    # negative zero, a NaN and a zero divisor.
    @numbers """
    .decl n(a: int8, b: int16, c: int32, d: int64, e: uint8, f: uint16, g: uint32,
            h: uint64, x: f32, y: f64) mutable
    .input n

    .decl same(a: int8, b: int16, c: int32, d: int64, e: uint8, f: uint16, g: uint32,
               h: uint64, x: f32, y: f64)
    same(a, b, c, d, e, f, g, h, x, y) :- n(a, b, c, d, e, f, g, h, x, y).
    .output same

    .decl up8(a: int8, next: int8)
    up8(a, a + 1) :- n(a, _, _, _, _, _, _, _, _, _).
    .output up8

    .decl upu8(e: uint8, next: uint8)
    upu8(e, e + 1) :- n(_, _, _, _, e, _, _, _, _, _).
    .output upu8

    .decl twice64(d: int64, twice: int64)
    twice64(d, d * 2) :- n(_, _, _, d, _, _, _, _, _, _).
    .output twice64

    .decl upu64(h: uint64, next: uint64)
    upu64(h, h + 1) :- n(_, _, _, _, _, _, _, h, _, _).
    .output upu64

    .decl above(h: uint64)
    above(h) :- n(_, _, _, _, _, _, _, h, _, _), h > 9223372036854775807.
    .output above

    .decl below(d: int64)
    below(d) :- n(_, _, _, d, _, _, _, _, _, _), d < 0.
    .output below

    .decl zero(x: f32)
    zero(x) :- n(_, _, _, _, _, _, _, _, x, _), x = 0.0.
    .output zero

    .decl halves(y: f64, half: f64, inverse: f64, text: symbol)
    halves(y, y / 2.0, 1.0 / y, to_string(y)) :- n(_, _, _, _, _, _, _, _, _, y).
    .output halves

    .decl count64(n: int64)
    count64(c) :- c = count : { n(_, _, _, d, _, _, _, _, _, _) }.
    .output count64

    .decl sum64(s: int64)
    sum64(s) :- s = sum d : { n(_, _, _, d, _, _, _, _, _, _) }.
    .output sum64

    .decl extremes(least: uint64, most: uint64)
    extremes(l, m) :- l = min h : { n(_, _, _, _, _, _, _, h, _, _) },
                      m = max k : { n(_, _, _, _, _, _, _, k, _, _) }.
    .output extremes

    .decl average(m: f64)
    average(m) :- m = mean y : { n(_, _, _, _, _, _, _, _, _, y) }.
    .output average

    .decl lowest(k: symbol, d: min<int64>)
    lowest("all", d) :- n(_, _, _, d, _, _, _, _, _, _).
    .output lowest

    .decl highest(k: symbol, y: max<f64>)
    highest("all", y) :- n(_, _, _, _, _, _, _, _, _, y).
    .output highest

    .type W = (d: int64, h: uint64, y: f64)
    .decl packed(p: W)
    packed(p) :- n(_, _, _, d, _, _, _, h, _, y), p = (d, h, y).
    .decl unpacked(d: int64, h: uint64, y: f64)
    unpacked(d, h, y) :- packed(p), p = (d, h, y).
    .output unpacked

    .decl ids(d: int64, id: uint64)
    ids(d, hash("k", d, y)) :- n(_, _, _, d, _, _, _, _, _, y).
    .output ids
    """

    # `hash`'s id of `values` as its specification gives it, on the BEAM.
    defp hash_id(values) do
      encoding =
        for value <- values, into: <<>> do
          case value do
            text when is_binary(text) -> <<"s", byte_size(text)::64, text::binary>>
            n when is_integer(n) -> <<"i", n::signed-128>>
            x when x == 0.0 -> <<"f", 0::64>>
            x when is_float(x) -> <<"f", x::float-64>>
          end
        end

      <<id::64, _::binary>> = :crypto.hash(:sha256, encoding)
      Integer.to_string(id)
    end

    test "both engines hold, compute with and write every numeric type as its own",
         %{tmp_dir: tmp} do
      program = Path.join(tmp, "numbers.dl")
      File.write!(program, @numbers)

      facts =
        facts!(Path.join(tmp, "facts"),
          n: [
            ~w(127 -32768 2147483647 -9223372036854775808 255 65535 4294967295
               18446744073709551615 1.5 0.25),
            ~w(-1 2 -3 4611686018427387904 0 1 2 9223372036854775808 -0.0 -2.5),
            ~w(0 0 0 10 1 1 1 5 NaN 0.0)
          ]
        )

      min64 = "-9223372036854775808"

      for engine <- [:generic, :compiled] do
        assert {:ok, results} = FlowLog.run(facts, program, engine: engine), "#{engine}"

        assert results == %{
                 # A float's `-0` is written `0`; a NaN as `NaN`.
                 "same" => [
                   ~w(-1 2 -3 4611686018427387904 0 1 2 9223372036854775808 0 -2.5),
                   ~w(0 0 0 10 1 1 1 5 NaN 0),
                   ~w(127 -32768 2147483647 #{min64} 255 65535 4294967295
                      18446744073709551615 1.5 0.25)
                 ],
                 # Each has no value past its own width: 127 + 1 at `int8`,
                 # 255 + 1 at `uint8`, twice 2^62 or the least `int64`, and
                 # the greatest `uint64` plus one.
                 "up8" => [~w(-1 0), ~w(0 1)],
                 "upu8" => [~w(0 1), ~w(1 2)],
                 "twice64" => [~w(10 20)],
                 "upu64" => [~w(5 6), ~w(9223372036854775808 9223372036854775809)],
                 "above" => [~w(18446744073709551615), ~w(9223372036854775808)],
                 "below" => [[min64]],
                 # `-0` is `0`, as a compiled engine's `OrderedFloat` holds it.
                 "zero" => [["0"]],
                 # Float division by zero is IEEE's, not a partial function's.
                 "halves" => [
                   ~w(-2.5 -1.25 -0.4 -2.5),
                   ~w(0 0 inf 0),
                   ~w(0.25 0.125 4 0.25)
                 ],
                 "count64" => [["3"]],
                 "sum64" => [["-4611686018427387894"]],
                 "extremes" => [~w(5 18446744073709551615)],
                 "average" => [["-0.75"]],
                 "lowest" => [["all", min64]],
                 "highest" => [~w(all 0.25)],
                 "unpacked" => [
                   ~w(#{min64} 18446744073709551615 0.25),
                   ~w(10 5 0),
                   ~w(4611686018427387904 9223372036854775808 -2.5)
                 ],
                 "ids" =>
                   Enum.sort([
                     [min64, hash_id(["k", -9_223_372_036_854_775_808, 0.25])],
                     ["4611686018427387904", hash_id(["k", 4_611_686_018_427_387_904, -2.5])],
                     ["10", hash_id(["k", 10, 0.0])]
                   ])
               },
               "#{engine}"
      end
    end

    test "a number out of its column's range fails the commit, naming the type",
         %{tmp_dir: tmp} do
      program = Path.join(tmp, "numbers.dl")
      File.write!(program, @numbers)

      facts =
        facts!(Path.join(tmp, "facts"),
          n: [~w(128 0 0 0 0 0 0 0 0 0)]
        )

      for engine <- [:generic, :compiled] do
        assert {:error, {:flowlog_error, "bad_row", message}} =
                 FlowLog.run(facts, program, engine: engine),
               "#{engine}"

        assert message =~ "column 1 of a `n` row is not an 8-bit integer", "#{engine}"
      end
    end
  end

  describe "recursion" do
    @describetag :tmp_dir

    test "both engines run a loop past 65,536 rounds to its fixpoint", %{tmp_dir: tmp} do
      chain = Path.join(tmp, "chain.dl")

      # One row per round: a loop cut off at round 65,536 counts 65,536.
      File.write!(chain, """
      .decl n(m: number) mutable
      .input n
      .decl r(i: number)
      r(0) :- n(_).
      r(i + 1) :- r(i), n(m), i < m.
      .decl total(c: number)
      total(c) :- c = count : { r(i) }.
      .output total
      """)

      facts = facts!(Path.join(tmp, "facts"), n: [["70000"]])

      for engine <- [:generic, :compiled] do
        assert {:ok, %{"total" => [["70001"]]}} = FlowLog.run(facts, chain, engine: engine),
               "#{engine}"
      end
    end
  end

  describe "the query graph" do
    @describetag :tmp_dir

    test "reads a kept solve's rows back sorted", %{tmp_dir: tmp} do
      program = Argus.Test.Rules.write!(__MODULE__.Named, Path.join(tmp, "functions.dl"))

      store = Path.join(tmp, "store")
      modules = [Argus.Test.Fixtures.Quiet]
      assert {:ok, %{"named" => rows}} = Argus.analyze(modules, {:custom, program}, store: store)
      assert rows != []
      assert rows == Enum.sort(rows)
      # Again, from the store's action cache: the same rows.
      assert {:ok, %{"named" => ^rows}} = Argus.analyze(modules, {:custom, program}, store: store)
    end
  end

  for kind <- [:generic, :compiled] do
    @kind kind

    describe "#{kind}: an engine kept between commits" do
      @describetag :tmp_dir

      setup %{engines: engines}, do: %{built: Map.fetch!(engines, @kind)}

      test "applies only what changed, and writes only the outputs it moved",
           %{built: built, tmp_dir: tmp} do
        engine = start!(built)

        v1 =
          facts!(Path.join(tmp, "v1"),
            edge: [["a", "b"], ["b", "c"]],
            blocked: [],
            weight: [["a", "1"]]
          )

        out1 = Path.join(tmp, "out1")
        File.mkdir_p!(out1)

        inputs = Map.new(~w(edge blocked weight), &{&1, Path.join(v1, "#{&1}.facts")})
        assert {:ok, first} = Engine.commit(engine, out1, inputs, %{}, 60_000)

        assert Enum.sort(first.written) ==
                 ~w(edge_count.csv fanout.csv heaviest.csv hops.csv open.csv reach.csv source.facts)

        assert read!(out1, "reach.csv") == [["a", "b"], ["a", "c"], ["b", "c"]]

        # Drop b -> c: the reachability through it is retracted.
        v2 = facts!(Path.join(tmp, "v2"), edge: [["a", "b"]])
        out2 = Path.join(tmp, "out2")
        File.mkdir_p!(out2)

        assert {:ok, second} =
                 Engine.commit(
                   engine,
                   out2,
                   %{"edge" => Path.join(v2, "edge.facts")},
                   %{},
                   60_000
                 )

        assert Enum.sort(second.written) ==
                 ~w(edge_count.csv hops.csv open.csv reach.csv source.facts)

        assert second.inputs["edge"] == %{"rows" => 1, "added" => 0, "removed" => 1}
        assert read!(out2, "reach.csv") == [["a", "b"]]
        assert read!(out2, "open.csv") == [["a", "b"]]

        # Block b: only `open` moves, and b's fan-out, none, appears.
        v3 = facts!(Path.join(tmp, "v3"), blocked: [["b"]])
        out3 = Path.join(tmp, "out3")
        File.mkdir_p!(out3)

        assert {:ok, third} =
                 Engine.commit(
                   engine,
                   out3,
                   %{"blocked" => Path.join(v3, "blocked.facts")},
                   %{},
                   60_000
                 )

        assert Enum.sort(third.written) == ["fanout.csv", "open.csv"]
        assert read!(out3, "open.csv") == []
        assert read!(out3, "fanout.csv") == [["b", "0"]]
      end

      # Recursion, negation, lattices and aggregates, under any sequence of edits:
      # what a kept engine holds after each commit (the outputs it wrote,
      # and those it kept) is what a new engine finds from the same facts.
      property "agrees with a solve from scratch after every commit", %{
        built: built,
        tmp_dir: tmp
      } do
        node = member_of(~w(a b c d e))
        pair = tuple({node, node})

        step =
          fixed_map(%{
            "edge" => uniq_list_of(map(pair, &Tuple.to_list/1), max_length: 8),
            "blocked" => uniq_list_of(map(node, &[&1]), max_length: 3),
            "weight" =>
              uniq_list_of(map(tuple({node, integer(0..3)}), fn {n, w} -> [n, "#{w}"] end),
                max_length: 4
              )
          })

        check all(steps <- list_of(step, min_length: 1, max_length: 6), max_runs: 15) do
          run = Path.join(tmp, "run-#{System.unique_integer([:positive])}")
          kept = start!(built)

          Enum.reduce(Enum.with_index(steps), %{}, fn {facts, i}, held ->
            dir = facts!(Path.join(run, "facts-#{i}"), facts)
            paths = Map.new(facts, fn {name, _} -> {name, Path.join(dir, "#{name}.facts")} end)

            out = Path.join(run, "kept-#{i}")
            File.mkdir_p!(out)
            {:ok, commit} = Engine.commit(kept, out, paths, %{}, 60_000)
            held = Map.merge(held, Map.new(commit.written, &{&1, read!(out, &1)}))

            fresh = start!(built)
            scratch = Path.join(run, "fresh-#{i}")
            File.mkdir_p!(scratch)
            {:ok, solved} = Engine.commit(fresh, scratch, paths, %{}, 60_000)
            Engine.stop(fresh)

            assert held == Map.new(solved.written, &{&1, read!(scratch, &1)}),
                   "commit #{i} of #{inspect(steps)}"

            held
          end)

          Engine.stop(kept)
        end
      end

      test "a commit that changes nothing writes nothing", %{built: built, tmp_dir: tmp} do
        engine = start!(built)
        v1 = facts!(Path.join(tmp, "v1"), edge: [["a", "b"]], blocked: [], weight: [])
        inputs = Map.new(~w(edge blocked weight), &{&1, Path.join(v1, "#{&1}.facts")})
        assert {:ok, _} = Engine.commit(engine, tmp, inputs, %{}, 60_000)
        assert {:ok, %{written: []}} = Engine.commit(engine, tmp, inputs, %{}, 60_000)
        # Unless asked to write them all again (their files were lost).
        assert {:ok, %{written: written}} =
                 Engine.commit(engine, tmp, %{}, %{}, 60_000, rewrite: true)

        assert length(written) == 7
      end

      test "a previous file that is not what the engine holds is refused",
           %{built: built, tmp_dir: tmp} do
        engine = start!(built)
        v1 = facts!(Path.join(tmp, "v1"), edge: [["a", "b"]], blocked: [], weight: [])
        v2 = facts!(Path.join(tmp, "v2"), edge: [["a", "b"], ["b", "c"]])
        inputs = Map.new(~w(edge blocked weight), &{&1, Path.join(v1, "#{&1}.facts")})
        assert {:ok, _} = Engine.commit(engine, tmp, inputs, %{}, 60_000)

        # The engine holds v1's edges: v2's own file is not what it diffs.
        stale = %{"edge" => {Path.join(v2, "edge.facts"), Path.join(v2, "edge.facts")}}

        assert {:error, {:flowlog_error, "stale_previous", message}} =
                 Engine.commit(engine, tmp, stale, %{}, 60_000)

        assert message =~ "edge"

        # Named with the file it was committed from, the change applies.
        out = Path.join(tmp, "out")
        File.mkdir_p!(out)
        fresh = %{"edge" => {Path.join(v2, "edge.facts"), Path.join(v1, "edge.facts")}}
        assert {:ok, _} = Engine.commit(engine, out, fresh, %{}, 60_000)
        assert read!(out, "reach.csv") == [["a", "b"], ["a", "c"], ["b", "c"]]
      end

      test "an engine says the memory it holds and has held at most",
           %{built: built, tmp_dir: tmp} do
        engine = start!(built)
        v1 = facts!(Path.join(tmp, "v1"), edge: [["a", "b"]], blocked: [], weight: [])
        inputs = Map.new(~w(edge blocked weight), &{&1, Path.join(v1, "#{&1}.facts")})
        assert {:ok, _} = Engine.commit(engine, tmp, inputs, %{}, 60_000)

        assert {:ok, %{bytes: bytes, peak_bytes: peak}} = Engine.usage(engine)
        assert bytes > 0
        assert peak >= bytes
        # Asking commits nothing: the engine still takes the next commit.
        assert {:ok, %{written: []}} = Engine.commit(engine, tmp, inputs, %{}, 60_000)
      end

      test "the first commit must load every input", %{built: built, tmp_dir: tmp} do
        engine = start!(built)
        v1 = facts!(Path.join(tmp, "v1"), edge: [["a", "b"]])

        assert {:error, {:flowlog_error, "missing_inputs", message}} =
                 Engine.commit(engine, tmp, %{"edge" => Path.join(v1, "edge.facts")}, %{}, 60_000)

        assert message =~ "blocked"
        assert message =~ "weight"
      end

      test "a relation the program does not read is refused", %{built: built, tmp_dir: tmp} do
        engine = start!(built)

        assert {:error, {:flowlog_error, "unknown_relation", message}} =
                 Engine.commit(
                   engine,
                   tmp,
                   %{"nope" => Path.join(tmp, "nope.facts")},
                   %{},
                   60_000
                 )

        assert message =~ "nope"
      end

      test "a malformed row fails its commit whole, and the engine goes on",
           %{built: built, tmp_dir: tmp} do
        engine = start!(built)
        v1 = facts!(Path.join(tmp, "v1"), edge: [["a", "b"]], blocked: [], weight: [["a", "2"]])
        inputs = Map.new(~w(edge blocked weight), &{&1, Path.join(v1, "#{&1}.facts")})
        assert {:ok, _} = Engine.commit(engine, tmp, inputs, %{}, 60_000)

        bad = Path.join(tmp, "bad")
        File.mkdir_p!(bad)
        File.write!(Path.join(bad, "edge.facts"), "a\tc\n")
        File.write!(Path.join(bad, "weight.facts"), "a\tmany\n")

        assert {:error, {:flowlog_error, "bad_row", message}} =
                 Engine.commit(
                   engine,
                   tmp,
                   %{
                     "edge" => Path.join(bad, "edge.facts"),
                     "weight" => Path.join(bad, "weight.facts")
                   },
                   %{},
                   60_000
                 )

        assert message =~ "not a 32-bit integer"

        # Neither half of the failed commit was applied.
        out = Path.join(tmp, "out")
        File.mkdir_p!(out)
        assert {:ok, _} = Engine.commit(engine, out, %{}, %{}, 60_000, rewrite: true)
        assert read!(out, "reach.csv") == [["a", "b"]]
        assert read!(out, "heaviest.csv") == [["a", "2"]]
      end

      test "an engine built for another program digest is refused", %{built: built} do
        Process.flag(:trap_exit, true)

        assert {:error, {:flowlog_stale_engine, _, "another", digest}} =
                 Engine.start_link(
                   executable: built.executable,
                   args: built.args,
                   digest: "another"
                 )

        assert digest == built.digest
      end
    end
  end

  # An engine that stops reading before it answers a request has its
  # port die as the request is written (:epipe) when it is still running,
  # and exits first otherwise: either way, what it logged is the reason,
  # never a broken pipe.
  test "an engine gone before it reads says what it logged" do
    Process.flag(:trap_exit, true)
    dir = Path.join(System.tmp_dir!(), "argus_engine_gone_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    {stub, log} = {Path.join(dir, "engine"), Path.join(dir, "engine.log")}

    File.write!(stub, """
    #!/bin/sh
    exec 3<&-
    echo "injected failure" >> "#{log}"
    sleep 0.2
    exit 1
    """)

    File.chmod!(stub, 0o755)

    for _ <- 1..20 do
      File.rm(log)

      assert {:error, {:flowlog_engine_exit, _, logged} = reason} =
               Engine.start_link(executable: stub, digest: "any", log: log)

      assert logged =~ "injected failure"
      assert FlowLog.describe_error(reason) =~ "injected failure"
    end
  end

  describe "a solve through the store" do
    @describetag :tmp_dir

    # An engine keeps no copy of its inputs: the store's entry of what it
    # holds is diffed against the next. One collected since cannot be.
    test "a held input whose entry the store lost is solved by a new engine",
         %{built: built, tmp_dir: tmp} do
      store = Blob.open!(Path.join(tmp, "store"))
      put = fn rows -> elem(Blob.put(store, Argus.Tsv.encode(rows)), 1) end
      {edge1, edge2} = {put.([["a", "b"]]), put.([["a", "b"], ["b", "c"]])}
      {blocked, weight} = {put.([]), put.([])}

      outputs =
        ~w(edge_count.csv fanout.csv heaviest.csv hops.csv open.csv reach.csv source.facts)

      spec = fn ->
        {:ok,
         %{
           lineage: {__MODULE__, tmp},
           owner: self(),
           start: [executable: built.executable, args: built.args, digest: built.digest]
         }}
      end

      inputs = fn edge ->
        [
          {"edge", {:cas, edge}, {:edge, edge}},
          {"blocked", {:cas, blocked}, :blocked},
          {"weight", {:cas, weight}, :weight}
        ]
      end

      assert {:ok, _} = Solve.run(store, :first, inputs.(edge1), outputs, spec, [])
      File.rm!(Blob.path(store, edge1))

      assert {:ok, %{"reach.csv" => reach}} =
               Solve.run(store, :second, inputs.(edge2), outputs, spec, [])

      assert {:ok, [["a", "b"], ["a", "c"], ["b", "c"]]} =
               Solve.rows(store, "reach.csv", reach)
    end

    test "a solve a limit stops keeps nothing, and is read while what it wrote is there",
         %{tmp_dir: tmp} do
      {:ok, built} = FlowLog.engine(limited!(tmp), engine: :generic, progress: false)
      store = Blob.open!(Path.join(tmp, "store"))
      {:ok, edge} = Blob.put(store, Argus.Tsv.encode(chain(20)))

      spec = fn ->
        {:ok,
         %{
           lineage: {__MODULE__, tmp},
           owner: self(),
           start: [executable: built.executable, args: built.args, digest: built.digest]
         }}
      end

      inputs = [{"edge", {:cas, edge}, {:edge, edge}}]

      # By default a stop is the limit it names.
      assert {:error, {:limitsize, "reach", rows, 6}} =
               Solve.run(store, :stopped, inputs, ["reach.csv"], spec, [])

      # A reader of the stop is handed it, and the rows of a file it wrote.
      stopped = fn stop, read ->
        assert %{relation: "reach", rows: ^rows, standing: %{"reach.csv" => :prefix}} = stop
        assert {:ok, [_ | _] = published} = read.("reach.csv")
        assert {:error, :enoent} = read.("other.csv")
        {:read, length(published)}
      end

      assert {:error, {:read, size}} =
               Solve.run(store, :stopped, inputs, ["reach.csv"], spec, stopped: stopped)

      assert size >= rows

      # Nothing of a stop is remembered: the solve is made again each time.
      assert {:error, {:limitsize, "reach", ^rows, 6}} =
               Solve.run(store, :stopped, inputs, ["reach.csv"], spec, [])
    end
  end

  describe "an engine's OS process" do
    @describetag :tmp_dir

    defp alive?(os_pid),
      do: match?({_, 0}, System.cmd("kill", ["-0", "#{os_pid}"], stderr_to_stdout: true))

    defp gone?(os_pid, tries \\ 50) do
      cond do
        not alive?(os_pid) -> true
        tries == 0 -> false
        true -> Process.sleep(100) && gone?(os_pid, tries - 1)
      end
    end

    test "is killed when a commit outlives its timeout", %{built: built, tmp_dir: tmp} do
      engine = start!(built)
      os_pid = Engine.os_pid(engine)
      # A long chain: its closure is millions of rows.
      chain = for i <- 1..3_000, do: ["n#{i}", "n#{i + 1}"]
      v1 = facts!(Path.join(tmp, "v1"), edge: chain, blocked: [], weight: [])
      inputs = Map.new(~w(edge blocked weight), &{&1, Path.join(v1, "#{&1}.facts")})

      assert {:error, :flowlog_timeout} = Engine.commit(engine, tmp, inputs, %{}, 50)
      assert gone?(os_pid)
    end

    test "ends when the process owning it dies", %{built: built} do
      parent = self()

      owner =
        spawn(fn ->
          {:ok, engine} =
            Engine.start_link(
              executable: built.executable,
              args: built.args,
              digest: built.digest
            )

          send(parent, {:os_pid, Engine.os_pid(engine)})
          Process.sleep(:infinity)
        end)

      assert_receive {:os_pid, os_pid}, 30_000
      assert alive?(os_pid)
      Process.exit(owner, :kill)
      assert gone?(os_pid)
    end
  end
end
