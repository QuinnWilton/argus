defmodule Argus.Test.Scenarios.UnsafeInput do
  @moduledoc """
  Scenario classes of the unsafe input analysis: a request's data
  handed to an operation that must not be given an outsider's, and
  the same operation in a library's export, which no request reaches
  and any caller feeds.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [:request_sink, :export_sink]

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
