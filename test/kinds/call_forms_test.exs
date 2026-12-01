defmodule Argus.Kinds.CallFormsTest.Rules do
  @moduledoc "What the arguments stage says of each call, by the function making it."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Staged.Arguments

  relation named(func: func_id, what: symbol, detail: symbol)
  output named

  rule named(f, "deserialization", s), do: unsafe_deserialization(func: f, safety: s)
  @doc "The function a call of `func` calls, by what the stage says the call is."
  relation calls(func: func_id, what: symbol, api: func_id)
  output calls

  rule calls(f, "decompression", api), do: unsafe_decompression(func: f, api: api)
  rule calls(f, "code", api), do: code_execution(_, f, api)
  rule named(f, "node", n), do: node_operation(_, f, n)
  rule named(f, "store", op), do: distributed_store_operation(func: f, operation: op)
  rule named(f, "global", op), do: global_operation(func: f, operation: op)
  rule named(f, "rpc", v), do: rpc_call(func: f, variant: v)

  relation rpc_names(func: func_id, target: remote_target)
  output rpc_names

  rule rpc_names(f, t) do
    rpc_call(id: i, func: f)
    rpc_target(i, t)
  end

  rule named(f, "global name", n), do: global_register(func: f, name: n)

  rule named(f, "monitor", t) do
    monitor_type(i, t)
    remote_call(id: i, caller: f)
  end

  rule named(f, "unread", r), do: call_imprecision(func: f, relation: r)

  rule named(f, "effect", category <> " " <> mode) do
    impure_call(caller: f, category: category, mode: mode)
  end

  relation waits(func: func_id, ms: int64)
  output waits

  rule waits(f, ms), do: sync_call_site(caller_func: f, timeout_ms: ms)

  relation timeout_param(func: func_id, param: number)
  output timeout_param

  rule timeout_param(f, k) do
    rpc_timeout_param(i, k)
    remote_call(id: i, caller: f)
  end

  output started_as

  rule calls(f, "applies", api), do: unknown_call(caller: f, api: api)
end

defmodule Argus.Kinds.CallFormsTest do
  @moduledoc """
  The arguments stage reads a call by the tables' rows whatever form the
  call takes: a function handed by name to a call that runs it on each
  element is called there; a `gen_statem` timeout tagged
  `:dirty_timeout` is the timeout; a manager, a monitor's kind or a
  timeout handed in is said to be unknown, and a spelled one is read.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.CallForms, as: Fixture

  setup_all do
    modules = nested(Fixture)

    %{
      rows: rows(modules, __MODULE__.Rules),
      blocking: found(modules, :blocking),
      unsafe_input: found(modules, :unsafe_input)
    }
  end

  # What the stage names at `module`'s function: [{what, detail}].
  defp named(rows, module, name, arity, what) do
    function = func(module, name, arity)
    for [^function, ^what, detail] <- rows["named"], do: detail
  end

  # The functions the stage says `module`'s function calls, each by its ID.
  defp calls(rows, module, name, arity, what) do
    function = func(module, name, arity)
    for [^function, ^what, api] <- rows["calls"], do: api
  end

  describe "a table's function handed by name to Enum" do
    test "is the table's call at the higher-order call", %{rows: rows} do
      on_each = Fixture.OnEach

      assert named(rows, on_each, :decode_all, 1, "deserialization") == ["validated"]
      assert calls(rows, on_each, :inflate_all, 1, "decompression") == [":zlib:gunzip/1"]
      assert calls(rows, on_each, :run_all, 1, "code") == ["Code:eval_string/1"]
      assert named(rows, on_each, :find_all, 1, "global") == ["whereis_name"]
      assert named(rows, on_each, :join_all, 1, "node") == ["connect_node"]
      assert named(rows, on_each, :read_all, 1, "store") == ["dirty_read"]
      assert named(rows, on_each, :collect, 1, "rpc") == ["yield"]
      assert [func(on_each, :collect, 1), {:dynamic}] in rows["rpc_names"]
    end

    test "is reported as the call is", %{blocking: blocking, unsafe_input: unsafe_input} do
      assert_reports(blocking, Fixture.OnEach, {:collect, 1}, "unbounded_wait/rpc")

      assert_reports(
        unsafe_input,
        Fixture.OnEach,
        {:inflate_all, 1},
        "sink_without_request_path/decompression"
      )

      assert_reports(unsafe_input, Fixture.OnEach, {:run_all, 1}, "code_caller_fed")
    end

    test "a function no table names is no such call", %{
      rows: rows,
      blocking: blocking,
      unsafe_input: unsafe_input
    } do
      assert rows_of(rows, "named", Fixture.OnEachNeighbour) ==
               [[func(Fixture.OnEachNeighbour, :find_all, 1), "effect", "process read"]]

      refute_reports(blocking, Fixture.OnEachNeighbour)
      refute_reports(unsafe_input, Fixture.OnEachNeighbour)
    end
  end

  describe "a gen_statem call's tagged timeout" do
    defp waits(rows, name, arity) do
      function = func(Fixture.TaggedTimeout, name, arity)
      for [^function, ms] <- rows["waits"], do: ms
    end

    test "is the timeout under :dirty_timeout, and for ever under :clean_timeout",
         %{rows: rows} do
      assert waits(rows, :bounded, 1) == ["5000"]
      assert waits(rows, :unbounded, 1) == ["-1"]
    end

    test "under a tag handed in is unknown", %{rows: rows} do
      assert waits(rows, :other_tag, 2) == ["0"]
    end
  end

  describe "what a call is handed" do
    test "an event manager handed in is unread; a module is read", %{rows: rows} do
      assert named(rows, Fixture.HandedIn, :notify, 2, "unread") == ["async_cast"]
      assert named(rows, Fixture.HandedIn, :notify_named, 1, "unread") == []
    end

    test "a monitor's kind handed in is dynamic; spelled, it is the kind", %{rows: rows} do
      assert named(rows, Fixture.HandedIn, :watch, 2, "monitor") == ["dynamic"]
      assert named(rows, Fixture.HandedIn, :watch_port, 1, "monitor") == ["port"]
    end

    test "a global name spelled at the call is the name", %{rows: rows} do
      assert named(rows, Fixture.GlobalName, :claim, 1, "global name") == [":call_forms_leader"]
      assert named(rows, Fixture.GlobalName, :claim, 2, "global name") == ["dynamic"]
    end

    test "a multicall's timeout that is the caller's parameter is that parameter",
         %{rows: rows} do
      function = func(Fixture.TimeoutHandedIn, :flush, 2)
      assert [[^function, "1"]] = rows["timeout_param"]
    end
  end

  describe ":gen.start/5" do
    test "starts its callback module as the behaviour it names first", %{rows: rows} do
      assert [inspect(Fixture.StartedByGen), ":gen_server"] in rows["started_as"]
    end

    test "for a behaviour that is no server starts nothing the stage knows", %{rows: rows} do
      assert rows_of(rows, "started_as", Fixture.StartedByOther) == []
    end
  end

  describe "a fun applied to a list of arguments" do
    test "is a call of the function it names, or of the module's own it captures",
         %{rows: rows} do
      applied = Fixture.AppliedFun

      assert calls(rows, applied, :by_name, 1, "applies") ==
               [func(Fixture.AppliedFun.Store, :put, 1)]

      assert calls(rows, applied, :by_closure, 1, "applies") == [func(applied, :local_put, 1)]
    end

    test "handed in is no call the stage can name", %{rows: rows} do
      assert calls(rows, Fixture.AppliedFun, :handed, 2, "applies") == []
    end
  end
end
