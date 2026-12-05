defmodule Argus.Extractors.Tls do
  @moduledoc false

  # TLS peer verification, where it is disabled and where it is left to the
  # default.
  #
  # Encryption without authentication is not security. A TLS connection that
  # does not verify the peer's certificate is confidential against a passive
  # observer and wide open to anyone who can answer for the host — which is
  # the threat TLS exists to address. The failure is silent by construction:
  # the connection succeeds, the data is encrypted, and nothing distinguishes
  # a verified session from an unverified one at runtime.
  #
  # Two shapes, and the second is the reason this is not a grep.
  #
  # ## Disabled outright
  #
  # `verify: :verify_none` is a literal, so it is exactly detectable — either
  # as a bare atom or nested inside a literal option list:
  #
  #     {:move, {:literal, [verify: :verify_none]}, {:x, 2}}
  #     {:move, {:atom, :verify_none}, {:x, 2}}
  #
  # A test or a comparison that reads a value against `:verify_none` sets
  # nothing: a function translating the option, `normalize(verify_none) ->
  # false`, names it only to recognise it. One against `:verify_peer`
  # alone is still a `"peer"` setting: a module that recognises a caller's
  # `verify_peer` takes a verified connection as a choice. One that tests
  # both modes (`normalize(verify_peer) -> true; normalize(verify_none) ->
  # false`) translates the option and offers nothing either way.
  #
  # ## Left to the default
  #
  # A TLS connect whose option list is a literal that never mentions `verify`
  # takes whatever the library defaults to. Erlang's `:ssl` client verified
  # nothing at all before OTP 26, and many wrappers still pass options through
  # without supplying one. Reading a call site tells you nothing here — the
  # absence is the finding, and absence is what a search cannot look for.
  #
  # Only literal option lists are examined. A list built at runtime is
  # recorded as unknown rather than guessed at, because a false "this is
  # insecure" on a call that configures itself properly is worse than silence.
  #
  # ## The server's side
  #
  # On a listening or accepting socket `verify: :verify_none` does not
  # switch off the check of a server's certificate: it tells the server
  # not to ask its clients for one, which is how nearly every server runs.
  # A setting is the server's when its value is made, in its function, into
  # the options of a server's call — `:ssl.listen/2`, `:ssl.handshake/2,3`
  # (the server's side of an accepted socket), a Ranch or Cowboy TLS
  # listener, a Plug.Cowboy, Bandit or ThousandIsland server — and goes
  # nowhere else: not into a client's connect, a return, a message, a
  # field. The options of a listener named only in a supervisor's child
  # list are data, not a call, and are not read.
  #
  # Only a TLS option of the server's is: `verify` in the options
  # themselves or under the keys that hold a server's TLS options
  # (`transport_options:`, `thousand_island_options:`, `socket_opts:`,
  # `options:`; `Argus.Extractors.Tls.Options`). A `verify_none` a server's
  # options carry under `plug:` or `handler_options:` is the plug's or the
  # handler's own — a reverse proxy's options for the upstream it dials —
  # and a client's. Nor is a server's that names what to check its clients
  # against (`cacerts`, `cacertfile`), a `verify_fun` or
  # `fail_if_no_peer_cert`: it meant to authenticate its clients, and
  # `verify_none` lets any client in. A server's call is its own site only
  # when its options ask no client certificate either.
  #
  # ## Emitted facts
  #
  # - `tls_verification(id, func, setting)` — `"none"` | `"peer"` | `"absent"`
  # - `tls_connect(id, func, api, opts)` — a TLS connect and how its options
  #   were supplied: `"literal"` | `"dynamic"`
  # - `tls_server_side(id, func)` — the setting at `id` configures a server
  #   that asks its clients for no certificate: the site of a server's call,
  #   or a mention whose value is made only into the TLS options of one

  @behaviour Argus.Extractor

  alias Argus.Extractor.Handed
  alias Argus.Extractor.Resolve
  alias Argus.Extractors.Tls.Options
  alias Argus.Instr
  alias Argus.Instr.Reaching
  alias Argus.InstrId

  import Argus.Extractor.Helpers, only: [match_remote_call: 1]
  import Argus.Extractor.Facts, only: [add_fact: 3]
  import Argus.Extractor.Terms, only: [mentions?: 2, proper_list?: 1, value_contains?: 2]

  # Calls that establish a TLS session and take an option list. The arity
  # here is the position of the options argument, zero-based.
  @tls_connects for {call, [options, "connect"]} <-
                      Argus.Tables.by_call(Argus.Rules.Clientlib.TlsTables, "tls_api"),
                    into: %{},
                    do: {call, options}

  # The calls that configure a server, and the position of their options:
  # where `:verify_none` means "do not ask the client for a certificate".
  @server_apis for {call, [options, "server"]} <-
                     Argus.Tables.by_call(Argus.Rules.Clientlib.TlsTables, "tls_api"),
                   into: %{},
                   do: {call, options}

  # The keys a server's TLS options sit under, and the options that say it
  # authenticates its clients.
  @tls_containers ~w(transport_options thousand_island_options socket_opts options)a
  @client_auth ~w(cacerts cacertfile verify_fun fail_if_no_peer_cert)a

  @comparisons Argus.Instr.equality_bifs()

  # Calls that build an option list of their arguments: a value handed to
  # one is in what it returns.
  @merges MapSet.new(
            Argus.Tables.calls(Argus.Rules.Clientlib.TlsTables, "option_merge_api") --
              Argus.Tables.calls(Argus.Rules.Clientlib.TlsTables, "option_merge_unfollowed")
          )

  # Instructions that build a value of what they read, or take one apart:
  # a value they read is in what they write.
  @structural [
    :put_list,
    :put_tuple2,
    :put_map_assoc,
    :put_map_exact,
    :update_record,
    :get_list,
    :get_hd,
    :get_tl,
    :get_tuple_element,
    :get_map_elements
  ]

  @impl true
  def relations,
    do: [
      :tls_connect,
      :tls_server_side,
      :tls_verification
    ]

  @impl true
  @doc false
  def candidate_instructions?(instructions) do
    Enum.any?(instructions, fn instruction ->
      mentions_atom?(instruction, :verify_none) or mentions_atom?(instruction, :verify_peer) or
        case match_remote_call(instruction) do
          {:ok, m, f, a} ->
            Map.has_key?(@tls_connects, {m, f, a}) or Map.has_key?(@server_apis, {m, f, a})

          :none ->
            false
        end
    end)
  end

  @impl true
  def extract(%{module: mod, functions: functions}) do
    Enum.reduce(functions, %{}, fn {:function, name, arity, _entry, instrs}, acc ->
      func_id = InstrId.func_id(mod, name, arity)

      instrs
      |> Enum.with_index()
      |> Enum.reduce(acc, fn {instr, idx}, inner ->
        inner
        |> emit_verification(func_id, instr, idx)
        |> emit_connect(func_id, instrs, instr, idx)
      end)
      |> emit_server_side(func_id, instrs)
    end)
  end

  # ── The server's side ──────────────────────────────────────────────

  # A server call's own site, and every `:verify_none` mention whose value
  # is read only where a server call takes its options — through what
  # builds or takes apart a value, and never anywhere else.
  defp emit_server_side(facts, func_id, instrs) do
    indexed = Enum.with_index(instrs)

    servers =
      for {instr, idx} <- indexed,
          {:ok, m, f, a} <- [match_remote_call(instr)],
          {:ok, pos} <- [Map.fetch(@server_apis, {m, f, a})],
          do: {idx, pos}

    mentions =
      for {instr, idx} <- indexed, mentions_atom?(instr, :verify_none), do: idx

    server_sites = Map.new(servers)

    options =
      Map.new(servers, fn {idx, pos} ->
        {idx, instrs |> Options.tree(idx, {:x, pos}) |> Options.entries()}
      end)

    facts =
      Enum.reduce(servers, facts, fn {idx, _pos}, acc ->
        if client_auth?(Map.fetch!(options, idx)),
          do: acc,
          else: add_fact(acc, :tls_server_side, [InstrId.mint(func_id, idx), func_id])
      end)

    if servers == [] or mentions == [] do
      facts
    else
      mentions
      |> Enum.reject(&Map.has_key?(server_sites, &1))
      |> Enum.filter(&only_server_options?(instrs, indexed, &1, server_sites))
      |> Enum.filter(&server_tls_option?(options, &1))
      |> Enum.reduce(facts, fn idx, acc ->
        add_fact(acc, :tls_server_side, [InstrId.mint(func_id, idx), func_id])
      end)
    end
  end

  # Each server call whose options hold the mention holds it as its own
  # TLS `verify`, and names nothing to check its clients with; and one
  # does hold it (a mention the options were built around some other way
  # is not read as the server's).
  defp server_tls_option?(options, mention) do
    holding =
      for {_idx, entries} <- options,
          paths = for({:value, path, :verify_none, ^mention} <- entries, do: path),
          paths != [],
          do: {entries, paths}

    holding != [] and
      Enum.all?(holding, fn {entries, paths} ->
        Enum.all?(paths, &tls_option?(&1, :verify)) and not client_auth?(entries)
      end)
  end

  defp client_auth?(entries) do
    Enum.any?(entries, fn
      {:key, path} -> Enum.any?(@client_auth, &tls_option?(path, &1))
      _value -> false
    end)
  end

  # `key` is a TLS option of the server's: at the top of its options, or
  # under keys that hold a server's TLS options.
  defp tls_option?(path, key) do
    List.last(path) == key and Enum.all?(Enum.drop(path, -1), &(&1 in @tls_containers))
  end

  # Every read of a value made of the mention is a server call's options,
  # a test, or an instruction that builds on it; and one server call reads
  # it, so it goes somewhere.
  defp only_server_options?(instrs, indexed, mention, server_sites) do
    reads =
      for {instr, idx} <- indexed,
          reg <- Instr.uses(instr),
          instrs |> made_of(idx, reg) |> Map.has_key?(mention),
          do: {idx, instr, reg}

    Enum.any?(reads, fn {idx, _instr, reg} -> server_options?(server_sites, idx, reg) end) and
      Enum.all?(reads, fn {idx, instr, reg} ->
        server_options?(server_sites, idx, reg) or passes_on?(instr) or test?(instr)
      end)
  end

  defp server_options?(server_sites, idx, reg) do
    case Map.fetch(server_sites, idx) do
      {:ok, pos} -> Instr.register(reg) == {:x, pos}
      :error -> false
    end
  end

  defp passes_on?(instr), do: structural?(instr) or merge?(instr) or copy?(instr)

  defp test?(instr), do: is_tuple(instr) and elem(instr, 0) == :test

  defp structural?(instr), do: is_tuple(instr) and elem(instr, 0) in @structural

  defp merge?(instr) do
    case match_remote_call(instr) do
      {:ok, m, f, a} -> MapSet.member?(@merges, {m, f, a})
      :none -> false
    end
  end

  defp copy?(instr), do: Enum.any?(Instr.defs(instr), &(Instr.copy_source(instr, &1) != nil))

  # The instructions the value in `reg` before `idx` is made of: the
  # writes that reach it and, through a copy, a structural instruction or
  # a merge, what those read. A map of their indexes: a MapSet threaded
  # through the walk is opaque to dialyzer.
  defp made_of(instrs, idx, reg), do: made_of(instrs, [{idx, Instr.register(reg)}], %{}, %{})

  defp made_of(_instrs, [], _seen, acc), do: acc

  defp made_of(instrs, [{idx, reg} = here | rest], seen, acc) do
    if Map.has_key?(seen, here) or not register?(reg) do
      made_of(instrs, rest, seen, acc)
    else
      {next, acc} =
        instrs
        |> Reaching.sources(idx, reg)
        |> Enum.reduce({rest, acc}, fn
          {:param, _}, state ->
            state

          at, {next, acc} ->
            instr = Reaching.at(instrs, at)

            reads =
              case Instr.copy_source(instr, reg) do
                {kind, _} = source when kind in [:x, :y] -> [source]
                _ -> if structural?(instr) or merge?(instr), do: Instr.uses(instr), else: []
              end

            {Enum.map(reads, &{at, Instr.register(&1)}) ++ next, Map.put(acc, at, true)}
        end)

      made_of(instrs, next, Map.put(seen, here, true), acc)
    end
  end

  defp register?({kind, n}) when kind in [:x, :y] and is_integer(n), do: true
  defp register?(_operand), do: false

  defp emit_verification(facts, func_id, instr, idx) do
    cond do
      # A test of both modes translates a caller's option, and offers nothing.
      compares?(instr) and mentions_atom?(instr, :verify_none) ->
        facts

      mentions_atom?(instr, :verify_none) ->
        add_fact(facts, :tls_verification, [InstrId.mint(func_id, idx), func_id, "none"])

      mentions_atom?(instr, :verify_peer) ->
        add_fact(facts, :tls_verification, [InstrId.mint(func_id, idx), func_id, "peer"])

      true ->
        facts
    end
  end

  defp emit_connect(facts, func_id, instrs, instr, idx) do
    with {:ok, m, f, a} <- match_remote_call(instr),
         {:ok, opts_pos} <- Map.fetch(@tls_connects, {m, f, a}) do
      api = InstrId.func_id(m, f, a)
      id = InstrId.mint(func_id, idx)

      case literal_options(instrs, idx, opts_pos) do
        {:ok, opts} ->
          facts
          |> add_fact(:tls_connect, [id, func_id, api, "literal"])
          |> add_fact(:tls_verification, [id, func_id, verification_of(opts)])

        :dynamic ->
          add_fact(facts, :tls_connect, [id, func_id, api, "dynamic"])
      end
    else
      _ -> facts
    end
  end

  # The option list the call is handed, where every write that reaches
  # its register spells one whole list, through the copies between
  # (`Resolve`): written at the call, bound to a variable first, or
  # placed by another argument's shuffle. Anything else (a register from
  # a function call, a list with a part built at runtime) is dynamic,
  # and dynamic is reported as such rather than guessed at.
  defp literal_options(instrs, call_idx, opts_pos) do
    register = {:x, opts_pos}

    # An improper option list is one the call would reject; it names no
    # verification mode.
    with {:ok, opts} when is_list(opts) <- Resolve.resolve_register(instrs, call_idx, register),
         true <- proper_list?(opts),
         false <- value_contains?(opts, &(&1 == :dynamic)) do
      {:ok, opts}
    else
      _ -> handed_options(instrs, call_idx, register)
    end
  end

  # The options a helper is handed, where they are its own parameter
  # and every caller hands the same list, all of it known
  # (`Argus.Extractor.Handed`): the caller's literal, one call on.
  defp handed_options(instrs, call_idx, register) do
    with [{:param, param}] <- Reaching.sources(instrs, call_idx, register),
         {:ok, opts} when is_list(opts) <- Handed.param(instrs, param),
         true <- proper_list?(opts),
         false <- value_contains?(opts, &(&1 == :dynamic)) do
      {:ok, opts}
    else
      _ -> :dynamic
    end
  end

  defp verification_of(opts) do
    case Keyword.get(opts, :verify) do
      :verify_none -> "none"
      :verify_peer -> "peer"
      nil -> "absent"
      _ -> "absent"
    end
  end

  defp compares?(instr) when is_tuple(instr) and tuple_size(instr) > 0 do
    case instr do
      {:bif, op, _fail, _args, _dst} -> op in @comparisons
      _ -> elem(instr, 0) in [:test, :select_val]
    end
  end

  defp compares?(_instr), do: false

  # The atom as an operand, or anywhere inside a literal operand's value.
  # Every instruction of every function passes through here, so the walk
  # is the improper-safe one: a literal iolist (`["x" | "y"]`) is common.
  defp mentions_atom?(instr, atom) do
    mentions?(instr, fn
      {:literal, value} -> value_contains?(value, &(&1 == atom))
      term -> term == atom
    end)
  end
end
