defmodule Argus.Test.Scenarios.UnsafeInput do
  @moduledoc """
  Scenario classes of the unsafe input analysis: a request's data
  handed to an operation that must not be given an outsider's, and
  the same operation in a library's export, which no request reaches
  and any caller feeds; and a child a request starts under a supervisor
  with no limit of its own, where nothing on the way admits it.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [:request_sink, :export_sink, :request_children, :admitted_children]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:request_sink) do
    [
      sink: [:atom, :binary_to_atom, :list_to_atom, :deserialization, :code, :command],
      # The callback the request comes in by.
      surface: [:live_view, :plug, :channel, :oban_job, :live_component],
      # The sink in the callback, one helper down, or two.
      where: [:inline, :helper, :helper_works, :two_helpers],
      # The repair: the operation's safe form where it has one, or the
      # same operation on the program's own text.
      repair: [:safe_form, :constant]
    ]
  end

  def shapes(:export_sink) do
    [
      sink: [:atom, :binary_to_atom, :list_to_atom, :deserialization],
      # The sink in the export, in a private helper it calls, or in
      # another export of the module that it calls, a delegate, or in
      # one that delegate calls in turn.
      where: [:inline, :helper, :helper_works, :exported, :two_exports],
      repair: [:safe_form, :constant]
    ]
  end

  # A request that starts a child and leaves it running, under a
  # supervisor with no `max_children`. Planted, some path from the
  # request to the start passes no admission control; repaired, every
  # path passes one of the kinds `Argus.Extractors.Admission` reads.
  # This class moves the start, the request's surface, the control's
  # place and what a planted module has where the control goes;
  # `admitted_children` asks each form of each control.
  def shapes(:request_children) do
    [
      start: [:dynamic_supervisor, :task_start_child, :task_async_nolink],
      surface: [:live_view, :plug],
      # The start in the callback; in a helper with work of its own, the
      # control around the call of the helper or in the helper; or in a
      # helper such a helper calls, likewise.
      where: [:inline, :helper_under, :helper_holds, :two_helpers_under, :two_helpers_hold],
      # What the planted module has in the control's place: nothing; a
      # control on one of two paths to the start; a count compared with
      # the start on the side above it; a comparison of the request's
      # own data; a count compared with a bound that is no number; an
      # admission function that also answers `:ok` beside its count; a
      # control asked once for a start made for each of the request's
      # jobs.
      flaw: [:none, :one_path, :lower, :param, :infinite, :answers_beside, :once_for_many],
      # The repair: a count compared with a limit, a semaphore asked, a
      # pool's worker held around the start, or the answer of an
      # admission function that compares a count with its limit.
      repair: [:count, :acquire, :pool, :answered]
    ]
  end

  # Each form of each control, in the plainest module that holds it: a
  # request whose callback starts the child. Planted, the start stands
  # alone.
  def shapes(:admitted_children) do
    [form: admission_forms()]
  end

  @doc """
  Every form of an admission control the extractor reads: each count
  read under the plainest comparison, each other spelling of the
  comparison over the plainest read, each pool call, each answer of an
  admission function, private or in a module of its own, and a count
  asked for each of the request's jobs, inside the loop over them.
  """
  @spec admission_forms() :: [term()]
  def admission_forms do
    for(read <- count_reads(), do: {:count, read, :below}) ++
      for(
        compare <- [:refuses_first, :above_refuses, :at_most, :guard],
        do: {:count, hd(count_reads()), compare}
      ) ++
      for(call <- pool_calls(), do: {:pool, call}) ++
      for(answer <- [:ok, :truthy, :tagged], limiter <- [:private, :module]) do
        {:answered, answer, limiter}
      end ++ [:each_counted]
  end

  @doc "The count reads the admission extractor knows."
  @spec count_reads() :: [mfa()]
  def count_reads, do: Argus.Extractors.Admission.count_reads()

  @doc "The pool calls the admission extractor knows."
  @spec pool_calls() :: [mfa()]
  def pool_calls, do: Argus.Extractors.Admission.pool_calls() |> Map.keys() |> Enum.sort()

  @doc """
  Whether the knobs are a shape of their class. A planted variant is
  paired with the plainest repair, and a pool's fun holds the call
  toward the start, so the control is around that call and not in the
  helper that starts.
  """
  @spec shape?(Scenarios.knobs()) :: boolean()
  def shape?(%{class: :request_children} = k) do
    repair = Map.get(k, :repair, :count)

    (Map.get(k, :flaw, :none) == :none or repair == :count) and
      (repair != :pool or Map.get(k, :where, :inline) not in [:helper_holds, :two_helpers_hold])
  end

  def shape?(_knobs), do: true

  @sink_kinds %{
    atom: "atom",
    binary_to_atom: "atom",
    list_to_atom: "atom",
    deserialization: "deserialization",
    code: "code",
    command: "command"
  }

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :request_sink, sink: sink, surface: surface} = k) do
    %{
      analysis: :unsafe_input,
      kind: "sink_reachable/#{Map.fetch!(@sink_kinds, sink)}/fed/#{surface}",
      family: "sink_",
      function: :any,
      also: also(k)
    }
  end

  def expectation(%{class: :export_sink, sink: sink} = k) do
    %{
      analysis: :unsafe_input,
      kind: "sink_without_request_path/#{Map.fetch!(@sink_kinds, sink)}",
      family: "sink_",
      function: :any,
      also: also(k)
    }
  end

  def expectation(%{class: class}) when class in [:request_children, :admitted_children] do
    %{
      analysis: :unsafe_input,
      kind: "unbounded_children_from_request",
      family: "unbounded_children",
      function: :any
    }
  end

  # No form of a decode bounds what a compressed term inflates to
  # before it is checked: the safe form is still reported as that.
  defp also(%{sink: :deserialization, repair: :safe_form}),
    do: [{:repaired, "compressed_etf_from_input"}]

  defp also(_knobs), do: []

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :request_sink} = k, planted?, _tag) do
    {inner, helpers} = placed(k, planted?)
    helpers = "  @compile {:no_warn_undefined, Plug.Crypto}\n" <> helpers

    case k.surface do
      :live_view ->
        "  @behaviour Phoenix.LiveView\n" <>
          "  def handle_event(\"save\", %{\"value\" => value}, socket) do\n" <>
          "#{Scenarios.pre(k)}    _ = #{inner}\n    {:noreply, socket}\n  end\n" <> helpers

      :live_component ->
        "  @behaviour Phoenix.LiveComponent\n" <>
          "  def handle_event(\"save\", %{\"value\" => value}, socket) do\n" <>
          "#{Scenarios.pre(k)}    _ = #{inner}\n    {:noreply, socket}\n  end\n" <> helpers

      :plug ->
        "  @behaviour Plug\n  def init(opts), do: opts\n" <>
          "  def call(conn, _opts) do\n#{Scenarios.pre(k)}    value = conn.params[\"value\"]\n" <>
          "    _ = #{inner}\n    conn\n  end\n" <> helpers

      :channel ->
        "  @behaviour Phoenix.Channel\n" <>
          "  def handle_in(\"save\", %{\"value\" => value}, socket) do\n" <>
          "#{Scenarios.pre(k)}    _ = #{inner}\n    {:noreply, socket}\n  end\n" <> helpers

      :oban_job ->
        "  @behaviour Oban.Worker\n" <>
          "  def perform(job) do\n#{Scenarios.pre(k)}    value = Map.get(job.args, \"value\")\n" <>
          "    _ = #{inner}\n    :ok\n  end\n" <> helpers
    end
  end

  def body(%{class: :export_sink} = k, planted?, _tag) do
    {inner, helpers} = placed(k, planted?)

    "  @compile {:no_warn_undefined, Plug.Crypto}\n" <>
      "  def convert(value) do\n#{Scenarios.pre(k)}    #{inner}\n  end\n" <> helpers
  end

  def body(%{class: :admitted_children, form: form} = k, planted?, tag) do
    control = if planted?, do: {:flaw, :none}, else: {:repair, form}

    children(
      %{start: :dynamic_supervisor, surface: :live_view, where: :inline, noise: k.noise},
      control,
      String.downcase(tag)
    )
  end

  def body(%{class: :request_children} = k, planted?, tag) do
    control =
      case {planted?, k.repair} do
        {true, _repair} -> {:flaw, k.flaw}
        {false, :count} -> {:repair, {:count, hd(count_reads()), :below}}
        {false, :acquire} -> {:repair, :acquire}
        {false, :pool} -> {:repair, {:pool, hd(pool_calls())}}
        {false, :answered} -> {:repair, {:answered, :ok, :private}}
      end

    children(k, control, String.downcase(tag))
  end

  # A module whose callback starts a child, under `control`: where the
  # knobs put the start and the control.
  defp children(k, control, low) do
    start = start(k.start)
    inside? = k.where in [:helper_holds, :two_helpers_hold] and match?({:repair, _}, control)

    # The start as the function that holds it spells it, and the call
    # of that function as the callback spells it: one of them under the
    # control.
    {held, called} =
      cond do
        k.where == :inline -> {controlled(control, start, low), nil}
        inside? -> {controlled(control, start, low), "launch(job)"}
        true -> {start, controlled(control, "launch(job)", low)}
      end

    helpers =
      cond do
        k.where == :inline ->
          ""

        k.where in [:helper_under, :helper_holds] ->
          "  defp launch(job) do\n    :erlang.yield()\n#{indent(held)}\n  end\n"

        true ->
          "  defp launch(job) do\n    :erlang.yield()\n    start_job(job)\n  end\n" <>
            "  defp start_job(job) do\n    :erlang.yield()\n#{indent(held)}\n  end\n"
      end

    entry = indent(called || held)

    supervisor =
      "  defmodule Sup do\n    use DynamicSupervisor\n" <>
        "    def start_link(o), do: DynamicSupervisor.start_link(__MODULE__, o, name: __MODULE__)\n" <>
        "    @impl true\n    def init(_), do: DynamicSupervisor.init(strategy: :one_for_one)\n  end\n"

    undefined = "  @compile {:no_warn_undefined, [Semaphore, NimblePool, :poolboy, :jobs]}\n"

    callback =
      case k.surface do
        :live_view ->
          "  @behaviour Phoenix.LiveView\n" <>
            "  def handle_event(\"run\", %{\"job\" => job}, socket) do\n" <>
            "#{Scenarios.pre(k)}#{entry}\n    {:noreply, socket}\n  end\n"

        :plug ->
          "  @behaviour Plug\n  def init(opts), do: opts\n" <>
            "  def call(conn, _opts) do\n#{Scenarios.pre(k)}    job = conn.params[\"job\"]\n" <>
            "#{entry}\n    conn\n  end\n"
      end

    undefined <> callback <> helpers <> limiter(control, low) <> supervisor
  end

  # A statement of several lines as a function's body holds it.
  defp indent(text), do: text |> String.split("\n") |> Enum.map_join("\n", &("    " <> &1))

  defp start(:dynamic_supervisor),
    do: "DynamicSupervisor.start_child(__MODULE__.Sup, {Agent, fn -> job end})"

  defp start(:task_start_child),
    do: "Task.Supervisor.start_child(__MODULE__.Tasks, fn -> send(:collector, job) end)"

  defp start(:task_async_nolink),
    do: "Task.Supervisor.async_nolink(__MODULE__.Tasks, fn -> send(:collector, job) end)"

  # A statement that runs `action` under a control, or under what a
  # planted module has in its place.
  defp controlled({:flaw, :none}, action, _low), do: "_ = #{action}"

  defp controlled({:flaw, :one_path}, action, low) do
    "if job == \"urgent\" do\n  #{action}\nelse\n" <>
      "  if #{count({:counters, :get, 2}, low)} < 100, do: #{action}, else: :busy\nend"
  end

  defp controlled({:flaw, :lower}, action, low),
    do: "if #{count({:counters, :get, 2}, low)} > 0, do: #{action}, else: :idle"

  defp controlled({:flaw, :param}, action, _low),
    do: "if byte_size(job) < 100, do: #{action}, else: :too_long"

  defp controlled({:flaw, :infinite}, action, low),
    do: "if #{count({:counters, :get, 2}, low)} < :infinity, do: #{action}, else: :busy"

  defp controlled({:flaw, :once_for_many}, action, low) do
    "if #{count({:counters, :get, 2}, low)} < 100 do\n" <>
      "  Enum.each(List.wrap(job), fn job -> #{action} end)\nelse\n  :busy\nend"
  end

  defp controlled({:flaw, :answers_beside}, action, _low),
    do: "case admit(job) do\n  :ok -> #{action}\n  {:error, :busy} -> :busy\nend"

  defp controlled({:repair, {:count, read, compare}}, action, low) do
    count = count(read, low)

    case compare do
      :below ->
        "if #{count} < 100, do: #{action}, else: :busy"

      :refuses_first ->
        "if #{count} >= 100 do\n  :busy\nelse\n  #{action}\nend"

      :above_refuses ->
        "if #{count} > 100 do\n  :busy\nelse\n  #{action}\nend"

      :at_most ->
        "if #{count} <= 100, do: #{action}, else: :busy"

      :guard ->
        "case #{count} do\n  running when running < 100 -> #{action}\n  _full -> :busy\nend"
    end
  end

  defp controlled({:repair, {:answered, answer, limiter}}, action, _low) do
    admit = if limiter == :module, do: "__MODULE__.Limiter.admit", else: "admit"

    case answer do
      :ok ->
        "case #{admit}() do\n  :ok -> #{action}\n  {:error, :busy} -> :busy\nend"

      :truthy ->
        "if #{admit}(), do: #{action}, else: :busy"

      :tagged ->
        "case #{admit}() do\n  {:ok, _slot} -> #{action}\n  {:error, :busy} -> :busy\nend"
    end
  end

  # The twin of `once_for_many`: the control under the loop.
  defp controlled({:repair, :each_counted}, action, low) do
    "Enum.each(List.wrap(job), fn job ->\n" <>
      "  if #{count({:counters, :get, 2}, low)} < 100, do: #{action}, else: :busy\nend)"
  end

  defp controlled({:repair, :acquire}, action, low),
    do: "if Semaphore.acquire(:jobs_#{low}, 100), do: #{action}, else: :busy"

  defp controlled({:repair, {:pool, call}}, action, low) do
    run = "fn _worker -> #{action} end"
    checked = "fn _from, _worker -> {#{action}, :ok} end"

    case call do
      {:poolboy, :transaction, 2} -> ":poolboy.transaction(:pool_#{low}, #{run})"
      {:poolboy, :transaction, 3} -> ":poolboy.transaction(:pool_#{low}, #{run}, 5_000)"
      {NimblePool, :checkout!, 3} -> "NimblePool.checkout!(:pool_#{low}, :run, #{checked})"
      {NimblePool, :checkout!, 4} -> "NimblePool.checkout!(:pool_#{low}, :run, #{checked}, 5_000)"
      {Semaphore, :call, 3} -> "Semaphore.call(:jobs_#{low}, 100, fn -> #{action} end)"
      {:jobs, :run, 2} -> ":jobs.run(:queue_#{low}, fn -> #{action} end)"
    end
  end

  # The admission function a module asks, where it asks one: it answers
  # by its count, or (planted) also admits a job whatever the count is.
  defp limiter({:flaw, :answers_beside}, low) do
    "  defp admit(job) do\n    running = #{count({:counters, :get, 2}, low)}\n    :erlang.yield()\n" <>
      "    if job == \"urgent\" or running < 100, do: :ok, else: {:error, :busy}\n  end\n"
  end

  defp limiter({:repair, {:answered, answer, limiter}}, low) do
    count = count({:counters, :get, 2}, low)

    {admits, refuses} =
      case answer do
        :ok -> {":ok", "{:error, :busy}"}
        :truthy -> {"true", "false"}
        :tagged -> {"{:ok, running}", "{:error, :busy}"}
      end

    body =
      "    running = #{count}\n    :erlang.yield()\n" <>
        "    if running < 100, do: #{admits}, else: #{refuses}\n"

    case limiter do
      :private ->
        "  defp admit do\n#{body}  end\n"

      :module ->
        "  defmodule Limiter do\n    def admit do\n" <>
          indent(String.trim_trailing(body, "\n")) <> "\n    end\n  end\n"
    end
  end

  defp limiter(_control, _low), do: ""

  # A count of what runs, read each way the admission extractor knows.
  defp count({:counters, :get, 2}, _low), do: ":counters.get(:persistent_term.get(__MODULE__), 1)"
  defp count({:atomics, :get, 2}, _low), do: ":atomics.get(:persistent_term.get(__MODULE__), 1)"

  defp count({:atomics, :add_get, 3}, _low),
    do: ":atomics.add_get(:persistent_term.get(__MODULE__), 1, 1)"

  defp count({:atomics, :sub_get, 3}, _low),
    do: ":atomics.sub_get(:persistent_term.get(__MODULE__), 1, -1)"

  defp count({:ets, :update_counter, 3}, low),
    do: ":ets.update_counter(:running_#{low}, :jobs, 1)"

  defp count({:ets, :update_counter, 4}, low),
    do: ":ets.update_counter(:running_#{low}, :jobs, 1, {:jobs, 0})"

  defp count({:ets, :select_count, 2}, low),
    do: ":ets.select_count(:running_#{low}, [{{:_, :running}, [], [true]}])"

  defp count({:ets, :info, 2}, low), do: ":ets.info(:running_#{low}, :size)"

  defp count({DynamicSupervisor, :count_children, 1}, _low),
    do: "DynamicSupervisor.count_children(__MODULE__.Sup).active"

  defp count({DynamicSupervisor, :which_children, 1}, _low),
    do: "length(DynamicSupervisor.which_children(__MODULE__.Sup))"

  defp count({Supervisor, :count_children, 1}, _low),
    do: "Supervisor.count_children(__MODULE__.Sup).active"

  defp count({Supervisor, :which_children, 1}, _low),
    do: "length(Supervisor.which_children(__MODULE__.Sup))"

  defp count({:supervisor, :count_children, 1}, _low),
    do: ":proplists.get_value(:active, :supervisor.count_children(__MODULE__.Sup))"

  defp count({:supervisor, :which_children, 1}, _low),
    do: "length(:supervisor.which_children(__MODULE__.Sup))"

  defp count({Task.Supervisor, :children, 1}, _low),
    do: "length(Task.Supervisor.children(__MODULE__.Tasks))"

  defp count({Registry, :count, 1}, low), do: "Registry.count(:jobs_#{low})"

  defp count({Registry, :count_match, 3}, low),
    do: "Registry.count_match(:jobs_#{low}, :job, :_)"

  defp count({Registry, :count_match, 4}, low),
    do: "Registry.count_match(:jobs_#{low}, :job, :_, [])"

  defp count({Registry, :count_select, 2}, low),
    do: "Registry.count_select(:jobs_#{low}, [{{:_, :_, :_}, [], [true]}])"

  # The sink's expression over `value`, where the knobs put it, and
  # the helpers that hold it.
  defp placed(k, planted?) do
    constant? = not planted? and k.repair == :constant
    safe? = not planted? and k.repair == :safe_form
    sink = sink(k.sink, safe?)

    cond do
      # The value is still taken, and the sink given text of its own.
      constant? ->
        {"{value, #{String.replace(sink, "value", constant(k.sink))}}", ""}

      k.where == :inline ->
        {sink, ""}

      Scenarios.helper?(k.where) ->
        {"convert_value(value)", Scenarios.helper(k.where, "convert_value(value)", sink)}

      k.where == :exported ->
        {"convert_value(value)", "  def convert_value(value), do: #{sink}\n"}

      k.where == :two_exports ->
        {"convert_value(value)",
         "  def convert_value(value), do: convert_bytes(value)\n" <>
           "  def convert_bytes(value), do: #{sink}\n"}

      k.where == :two_helpers ->
        {"prepare(value)",
         "  defp prepare(value), do: convert_value(value)\n" <>
           "  defp convert_value(value), do: #{sink}\n"}
    end
  end

  defp sink(:atom, false), do: "String.to_atom(value)"
  defp sink(:atom, true), do: "String.to_existing_atom(value)"
  defp sink(:binary_to_atom, false), do: ":erlang.binary_to_atom(value, :utf8)"
  defp sink(:binary_to_atom, true), do: ":erlang.binary_to_existing_atom(value, :utf8)"
  defp sink(:list_to_atom, false), do: ":erlang.list_to_atom(value)"
  defp sink(:list_to_atom, true), do: ":erlang.list_to_existing_atom(value)"
  defp sink(:deserialization, false), do: ":erlang.binary_to_term(value)"
  # `:safe` alone bounds the atoms a decode makes and not what the
  # term is: the form that also refuses a fun is the safe one.
  defp sink(:deserialization, true),
    do: "Plug.Crypto.non_executable_binary_to_term(value, [:safe])"

  defp sink(:code, false), do: "Code.eval_string(value)"
  # Code has no safe form to run: the text is parsed and not run.
  defp sink(:code, true), do: "Code.string_to_quoted(value, existing_atoms_only: true)"
  defp sink(:command, false), do: "System.cmd(value, [])"
  # The program is the module's own, and the value one argument to it.
  defp sink(:command, true), do: "System.cmd(\"logger\", [value])"

  defp constant(:list_to_atom), do: "~c\"fixed\""
  defp constant(:deserialization), do: "<<131, 106>>"
  defp constant(:code), do: "\"1 + 1\""
  defp constant(:command), do: "\"logger\""
  defp constant(_atom), do: "\"fixed\""
end
