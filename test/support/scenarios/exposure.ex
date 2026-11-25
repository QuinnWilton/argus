defmodule Argus.Test.Scenarios.Exposure do
  @moduledoc """
  Scenario classes of the exposure analysis: a TLS connect that checks
  no certificate, one whose options say nothing of checking, and a
  schema whose secret field `inspect/1` prints.
  """

  alias Argus.Test.Scenarios

  @classes [:verify_none, :verify_unsaid, :secret_printed]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:verify_none) do
    [
      # The connect: `:ssl.connect/4`, `/3`, a socket upgraded, or an
      # HTTP request with the options under `:ssl`.
      call: [:connect4, :connect3, :upgrade, :httpc],
      # The options spelled in the call, bound first, built by a
      # helper, or added to a list by `Keyword.put/3`.
      options: [:inline, :bound, :helper, :put],
      # The repair: the certificate checked, or the options the
      # caller's.
      repair: [:verify_peer, :callers]
    ]
  end

  def shapes(:verify_unsaid) do
    [
      call: [:connect4, :connect3],
      options: [:inline, :bound, :helper],
      repair: [:verify_peer, :callers]
    ]
  end

  def shapes(:secret_printed) do
    [
      # A field of each kind of secret a name is read as.
      field: [:api_key, :password, :access_token, :client_secret, :private_key, :session_token],
      # The repair: the field redacted, left out of a derived
      # `Inspect` by `:except`, or not among those `:only` lists.
      repair: [:redact, :derive_except, :derive_only]
    ]
  end

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :verify_none}) do
    %{
      analysis: :exposure,
      kind: "disables_verification",
      family: "disables_verification",
      # Reported where the option is set: the connect, or the helper.
      function: :any
    }
  end

  def expectation(%{class: :verify_unsaid}) do
    %{
      analysis: :exposure,
      kind: "relies_on_default_verification",
      family: "relies_on_default_verification",
      function: :any
    }
  end

  def expectation(%{class: :secret_printed}) do
    %{
      analysis: :exposure,
      kind: "unredacted_secret",
      family: "unredacted_secret",
      function: :any
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :verify_none} = k, planted?, _tag) do
    connect(
      k,
      planted?,
      "[verify: :verify_none, active: false]",
      "Keyword.put([active: false], :verify, :verify_none)"
    )
  end

  def body(%{class: :verify_unsaid} = k, planted?, _tag) do
    connect(k, planted?, "[active: false]", nil)
  end

  def body(%{class: :secret_printed} = k, planted?, _tag) do
    redacted = if not planted? and k.repair == :redact, do: "[:#{k.field}]", else: "[]"

    derive =
      cond do
        planted? -> ""
        k.repair == :derive_except -> "  @derive {Inspect, except: [:#{k.field}]}\n"
        k.repair == :derive_only -> "  @derive {Inspect, only: [:id, :name]}\n"
        true -> ""
      end

    derive <>
      "  defstruct [:id, :name, :#{k.field}]\n" <>
      "  def __schema__(:fields), do: [:id, :name, :#{k.field}]\n" <>
      "  def __schema__(:redact_fields), do: #{redacted}\n" <>
      "  def __schema__(_other), do: nil\n" <>
      "  def named(name) do\n#{Scenarios.pre(k)}    %__MODULE__{name: name}\n  end\n"
  end

  # A module that connects with `flawed` options (`put` is the same
  # list built by `Keyword.put/3`), or repaired.
  defp connect(k, planted?, flawed, put) do
    safe = "[verify: :verify_peer, cacerts: :public_key.cacerts_get(), active: false]"
    callers? = not planted? and k.repair == :callers
    literal = if planted?, do: flawed, else: safe
    built = if planted? and k.options == :put, do: put, else: literal

    {setup, options, helper} =
      cond do
        callers? -> {"", "options", ""}
        k.options == :inline -> {"", built, ""}
        k.options == :put -> {"    options = #{built}\n", "options", ""}
        k.options == :bound -> {"    options = #{built}\n", "options", ""}
        k.options == :helper -> {"", "options()", "  defp options, do: #{built}\n"}
      end

    call =
      case k.call do
        :connect4 -> ":ssl.connect(host, 443, #{options}, 5_000)"
        :connect3 -> ":ssl.connect(host, 443, #{options})"
        :upgrade -> ":ssl.connect(host, #{options}, 5_000)"
        :httpc -> ":httpc.request(:get, {host, []}, [ssl: #{options}], [])"
      end

    params = if callers?, do: "host, options", else: "host"

    "  def connect(#{params}) do\n#{Scenarios.pre(k)}#{setup}    #{call}\n  end\n" <> helper
  end
end
