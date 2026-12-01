defmodule Argus.ClientlibTest.Rules do
  @moduledoc "Each predicate of the vocabulary under a kind of its own, in one relation."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp

  relation out(kind: symbol, a: symbol, b: symbol)
  output out

  # A function is spelled as its ID where the column holds text.
  rule out("enclosing", f_text, o_text) do
    enclosing_function(f, o)
    func_text(f, f_text)
    func_text(o, o_text)
  end

  rule out("sole", f_text, c_text) do
    sole_closure(f, c)
    func_text(f, f_text)
    func_text(c, c_text)
  end

  rule out("blocking", f_text, "") do
    blocking_receive(f)
    func_text(f, f_text)
  end

  rule out("timed", f_text, "") do
    timed_receive(f)
    func_text(f, f_text)
  end

  rule out("takes", m, name), do: receives_message(m, {:atom, name})
  rule out("takes", m, "any"), do: receives_message(m, {:any})

  rule out("catches", f_text, c) do
    catches_class(f, c)
    func_text(f, f_text)
  end

  rule out("site", id, c), do: site_catches_class(id: id, class: c)
  rule out("process", m, ""), do: process_module(m)
  rule out("statem", m, ""), do: statem_process(m)

  rule out("partial", m, f_text) do
    partial_handle_info(m, f)
    func_text(f, f_text)
  end

  rule out("sibling", a, b), do: sibling(a: a, b: b)

  rule out("sup_op", f_text, op) do
    supervisor_management_call(func: f, operation: op)
    func_text(f, f_text)
  end

  rule out("deferral", m, k), do: deferral_path(m, k)

  rule out("init_dependency", m, to) do
    init_dependency(mod: m, to_mod: t, kind: "call")
    module_text(t, to)
  end

  rule out("handler_dependency", m, to) do
    handler_dependency(mod: m, callback: "handle_call", to_mod: t, kind: "call")
    module_text(t, to)
  end

  rule out("module_dep", m, to) do
    module_sync_dependency(from_mod: m, to_mod: t)
    module_text(t, to)
  end
end

defmodule Argus.ClientlibTest do
  @moduledoc """
  The vocabulary under `Argus.Rules.Clientlib`, run over hand-written
  facts: each predicate says what its name says.

  The program includes the real `Imports` and `Otp` modules, so every
  schema relation is declared as the analyses see it; the facts not
  named here are empty, and the points-to stage is derived from them.
  """
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Schema
  alias Argus.Test.Facts, as: TestFacts
  alias Argus.Test.Files

  # M is a GenServer whose init and handle_call wait on W; W is a
  # GenServer; S a gen_statem; T a GenServer whose handle_info is total.
  @facts %{
    "function_def" => [
      ~w(M:init/1 M init 1 1),
      ~w(M:f/0 M f 0 1),
      ~w(M:g/0 M g 0 1),
      ~w(M:handle_info/2 M handle_info 2 1),
      ~w(M:handle_call/3 M handle_call 3 1),
      ~w(M:helper/0 M helper 0 0),
      ~w(W:handle_call/3 W handle_call 3 1),
      ~w(S:handle_event/4 S handle_event 4 1),
      ~w(T:handle_info/2 T handle_info 2 1)
    ],
    "implements_behaviour" => [
      ~w(M GenServer),
      ~w(W GenServer),
      ~w(S GenStateMachine),
      ~w(T GenServer)
    ],
    # f builds one closure, which builds another; g builds two.
    "closure_def" => [
      ~w(M:f/0 M:f_c1/0),
      ~w(M:f_c1/0 M:f_c2/0),
      ~w(M:g/0 M:g_c1/0),
      ~w(M:g/0 M:g_c2/0)
    ],
    "receive_start" => [~w(r1 M:f/0 1 0), ~w(r2 M:g/0 0 0)],
    "receive_pattern" => [["r1", "M:f/0", {:atom, ":tick"}], ["r2", "M:g/0", {:any}]],
    "catch_total" => [~w(t1 M:f/0 exit), ~w(t2 M:g/0 *)],
    "callback_total" => [~w(T:handle_info/2 handle_info)],
    "supervisor_child" => [~w(Sup 0 M permanent worker), ~w(Sup 1 W permanent worker)],
    "supervisor_call" => [~w(s1 M:f/0 Supervisor start_child Sup), ~w(s2 M:f/0 GenServer stop W)],
    "mailbox_writer" => [~w(w1 M:g/0 timer)],
    # init and handle_call both go through helper, which calls W.
    "sync_call" => [~w(M:helper/0 W)],
    "remote_call" => [~w(c1 M:init/1 M helper 0), ~w(c2 M:handle_call/3 M helper 0)],
    "local_call" => [~w(c1 M:init/1 M:helper/0 0), ~w(c2 M:handle_call/3 M:helper/0 0)]
  }

  # One solve the tests all read.
  setup_all do
    dir = Files.tmp_dir!("argus_clientlib")
    facts = Path.join(dir, "facts")
    File.mkdir_p!(facts)

    # Every input relation needs a facts file, empty or not.
    for name <-
          Schema.names() ++
            Argus.Staged.relations(:stage0) ++ Argus.Staged.relations(:arguments) do
      File.write!(Path.join(facts, "#{name}.facts"), "")
    end

    # The given relations of the schema's union types among them: these
    # facts hold no value, so each is empty.
    TestFacts.write!(facts, %{})

    # The call graph is stage 0's; here it is the local calls.
    call_edges = for [_, caller, callee, _] <- @facts["local_call"], do: [caller, callee]

    # A function's column is written as a fact file holds it.
    TestFacts.write!(facts, Map.put(@facts, "call_edge", call_edges))

    # Which process a pid can be, and which literal a parameter holds,
    # are the stages', derived from the same facts as the analyses
    # derive them.
    Argus.Test.Stages.derive_over_stage0!(facts)

    {:ok, %{"out" => rows}} = Argus.Test.Rules.run(__MODULE__.Rules, facts)

    out =
      rows
      |> Enum.group_by(&hd/1, fn [_, a, b] -> {a, b} end)
      |> Map.new(fn {k, v} -> {k, Enum.sort(v)} end)

    {:ok, out: out}
  end

  test "closures: every function owns itself; a closure's chain ends at a function", %{out: out} do
    assert {"M:f_c2/0", "M:f/0"} in out["enclosing"]
    assert {"M:f_c2/0", "M:f_c1/0"} in out["enclosing"]
    assert {"M:g/0", "M:g/0"} in out["enclosing"]
    # g builds two, so neither is its sole closure.
    assert out["sole"] == [{"M:f/0", "M:f_c1/0"}, {"M:f_c1/0", "M:f_c2/0"}]
  end

  test "receives: the blocking column and the clause patterns", %{out: out} do
    assert out["blocking"] == [{"M:f/0", ""}]
    assert out["timed"] == [{"M:g/0", ""}]
    assert out["takes"] == [{"M", ":tick"}, {"M", "any"}]
  end

  test "exceptions: a star handler catches every class", %{out: out} do
    assert out["catches"] == [
             {"M:f/0", "exit"},
             {"M:g/0", "error"},
             {"M:g/0", "exit"},
             {"M:g/0", "throw"}
           ]

    assert out["site"] == [{"t1", "exit"}, {"t2", "error"}, {"t2", "exit"}, {"t2", "throw"}]
  end

  test "process: behaviour modules, statems, partial handle_info", %{out: out} do
    assert out["process"] == [{"M", ""}, {"S", ""}, {"T", ""}, {"W", ""}]
    assert out["statem"] == [{"S", ""}]
    # T's handle_info has a catch-all; M's does not.
    assert out["partial"] == [{"M", "M:handle_info/2"}]
  end

  test "supervision: siblings both ways, management calls without GenServer.stop", %{out: out} do
    assert out["sibling"] == [{"M", "W"}, {"W", "M"}]
    assert out["sup_op"] == [{"M:f/0", "start_child"}]
  end

  test "startup and entries: deferral paths and what each entry waits on", %{out: out} do
    assert out["deferral"] == [{"M", "timer"}]
    assert out["init_dependency"] == [{"M", "W"}]
    assert out["handler_dependency"] == [{"M", "W"}]
    assert out["module_dep"] == [{"M", "W"}]
  end
end
