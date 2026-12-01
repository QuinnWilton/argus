defmodule Argus.Test.Scenarios.Exposure do
  @moduledoc """
  Scenario classes of the exposure analysis: a TLS connect that checks
  no certificate, one whose options say nothing of checking, and a
  schema whose secret field `inspect/1` prints.
  """

  @behaviour Argus.Test.Scenarios.Class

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
      # The options spelled in the call, bound first, the body of a
      # helper, built by a helper that does more, or added to a list by
      # `Keyword.put/3`.
      options: [:inline, :bound, :helper, :helper_works, :put],
      # The repair: the certificate checked, the options the caller's,
      # a module that can also connect checked, or a listener, whose
      # `verify_none` asks its clients for no certificate.
      repair: [:verify_peer, :callers, :offers_choice, :listener]
    ]
  end

  def shapes(:verify_unsaid) do
    [
      call: [:connect4, :connect3],
      options: [:inline, :bound, :helper, :helper_works],
      repair: [:verify_peer, :callers, :listener]
    ]
  end

  def shapes(:secret_printed) do
    [
      # A field of each kind of secret a name is read as.
      # A bare `token` is one in a schema named for a token.
      field: [
        :api_key,
        :password,
        :access_token,
        :client_secret,
        :private_key,
        :session_token,
        :token
      ],
      # The schema itself, or one embedded in another, which is where
      # a reader looks for it.
      schema: [:plain, :embedded],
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
        k.repair == :derive_except -> "    @derive {Inspect, except: [:#{k.field}]}\n"
        k.repair == :derive_only -> "    @derive {Inspect, only: [:id, :name]}\n"
        true -> ""
      end

    name = if k.field == :token, do: "ResetToken", else: "Account"

    schema = """
      defmodule #{name} do
        @moduledoc false
    #{derive}    defstruct [:id, :name, :#{k.field}]
        def __schema__(:fields), do: [:id, :name, :#{k.field}]
        def __schema__(:redact_fields), do: #{redacted}
        def __schema__(_other), do: nil
      end
    """

    holder =
      case k.schema do
        :plain ->
          ""

        :embedded ->
          """
            defmodule Profile do
              @moduledoc false
              def __schema__(:fields), do: [:id, :held]
              def __schema__(:redact_fields), do: []
              def __schema__(_other), do: nil
              def __schema__(:type, :id), do: :id

              def __schema__(:type, :held),
                do: {:parameterized, {Ecto.Embedded, %{cardinality: :one, related: #{name}}}}

              def __schema__(:association, _field), do: nil
              def __schema__(:embed, _field), do: nil
              def __schema__(:field_source, field), do: field
              def __schema__(:virtual_type, _field), do: nil
            end
          """
      end

    schema <>
      holder <>
      "  def named(name) do\n#{Scenarios.pre(k)}    %#{name}{name: name}\n  end\n"
  end

  # A module that connects with `flawed` options (`put` is the same
  # list built by `Keyword.put/3`), or repaired.
  defp connect(k, planted?, flawed, put) do
    safe = "[verify: :verify_peer, cacerts: :public_key.cacerts_get(), active: false]"
    repair = if planted?, do: nil, else: k.repair
    callers? = repair == :callers
    # A listener's options, and a module's that offers the choice, are
    # the flawed ones still.
    literal = if repair == :verify_peer, do: safe, else: flawed
    built = if repair != :verify_peer and k.options == :put, do: put, else: literal

    # A literal list in a client's connect is reported whatever else
    # the module offers: the choice excuses options built elsewhere, in
    # a function of their own. A helper whose body is the list alone is
    # read where it is called, and is the literal list.
    form =
      if repair == :offers_choice and k.options in [:inline, :bound, :helper],
        do: :helper_works,
        else: k.options

    k = %{k | options: form}

    {setup, options, helper} =
      cond do
        callers? -> {"", "options", ""}
        k.options == :inline -> {"", built, ""}
        k.options == :put -> {"    options = #{built}\n", "options", ""}
        k.options == :bound -> {"    options = #{built}\n", "options", ""}
        true -> {"", "options()", Scenarios.helper(k.options, "options", built)}
      end

    call =
      case {repair, k.call} do
        {:listener, _call} -> ":ssl.listen(host, #{options})"
        {_repair, :connect4} -> ":ssl.connect(host, 443, #{options}, 5_000)"
        {_repair, :connect3} -> ":ssl.connect(host, 443, #{options})"
        {_repair, :upgrade} -> ":ssl.connect(host, #{options}, 5_000)"
        {_repair, :httpc} -> ":httpc.request(:get, {host, []}, [ssl: #{options}], [])"
      end

    params = if callers?, do: "host, options", else: "host"

    # The same module connects checked where its caller asks it to.
    choice =
      if repair == :offers_choice,
        do: "  def connect(host, :checked), do: :ssl.connect(host, 443, #{safe}, 5_000)\n",
        else: ""

    "  def connect(#{params}) do\n#{Scenarios.pre(k)}#{setup}    #{call}\n  end\n" <>
      choice <> helper
  end
end
