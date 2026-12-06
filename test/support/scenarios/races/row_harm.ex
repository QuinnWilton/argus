defmodule Argus.Test.Scenarios.Races.RowHarm do
  @moduledoc """
  The `row_harm` class of the races scenarios
  (`Argus.Test.Scenarios.Races`): a read of an ETS row that decides a
  write of it, once for each harm two processes that both read first
  can do. A read that decides a write is no flaw by itself: the rules
  report it where they find what the second writer breaks, and each
  value of `harm` is one such witness, repaired by the one operation
  that reads and writes at once.
  """

  alias Argus.Test.Scenarios

  @harms [
    :clobber,
    :clobber_default,
    :clobber_array,
    :guarded,
    :marks_and_sends,
    :finds_and_sends,
    :finds_and_stops,
    :hands_to_helper,
    :minted,
    :minted_helper,
    :state_delete,
    :take,
    :stale_store,
    :stale_helper,
    :stale_update
  ]

  @stale [:stale_store, :stale_helper, :stale_update]

  @doc "The shape knobs, plainest first."
  @spec shapes() :: keyword([term()])
  def shapes do
    [
      # What the second of two writers breaks: counts made since the
      # read (by `update_counter`, with a default, in a counter array),
      # a newer value a guard let through, a message sent twice, a row
      # both found (and both tell its owner of, stop the child of, undo
      # the hooks of, or take), a minted value handed out and written
      # over, a lock released that another now holds, a cache filled
      # with what its source no longer says.
      harm: @harms,
      # The read, the write or neither in a helper with work of its
      # own, or both in exported accessors of one line that name the
      # table.
      helper: [:inline, :check, :act, :accessors]
    ]
  end

  @doc "What the planted module must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{harm: harm, helper: helper}) do
    kind = if harm in @stale, do: "stale_fill", else: "write"

    %{
      analysis: :races,
      kind: "ets_check_then_act/" <> kind,
      family: "ets_check_then_act",
      # A pair in accessors is reported where they are called, and one
      # in a helper with work of its own where the pair meets.
      function: if(helper in [:inline, :accessors], do: function(harm), else: :any)
    }
  end

  defp function(:clobber), do: {:hit, 1}
  defp function(:clobber_default), do: {:ensure, 1}
  defp function(:clobber_array), do: {:hit, 2}
  defp function(:guarded), do: {:put, 2}
  defp function(:marks_and_sends), do: {:handle, 2}
  defp function(:finds_and_sends), do: {:check, 1}
  defp function(:finds_and_stops), do: {:stop, 1}
  defp function(:hands_to_helper), do: {:stop_module, 1}
  defp function(:minted), do: {:token, 1}
  defp function(:minted_helper), do: {:token, 1}
  defp function(:state_delete), do: {:release, 2}
  defp function(:take), do: {:take, 1}
  defp function(stale) when stale in @stale, do: {:get, 1}

  @doc "The module's body, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(k, planted?, tag) do
    low = String.downcase(tag)
    t = ":rows_#{low}"
    harm = harm(k.harm, t, low)

    start =
      Map.get(harm, :start, "  def start, do: :ets.new(#{t}, [:named_table, :public])\n\n")

    if planted? do
      {read, write, helpers} = spell(k.helper, harm)
      start <> harm.planted.(Scenarios.pre(k), read, write) <> helpers
    else
      start <> harm.repaired.(Scenarios.pre(k))
    end
  end

  # The read and the write as the pair's function spells them, and the
  # helper one of them is in.
  defp spell(:inline, harm), do: {elem(harm.read, 1), elem(harm.write, 1), ""}

  defp spell(:check, %{read: {handed, read}} = harm),
    do: {"read_row(#{handed})", elem(harm.write, 1), "\n" <> helper("read_row(#{handed})", read)}

  defp spell(:act, %{write: {handed, write}} = harm),
    do:
      {elem(harm.read, 1), "write_row(#{handed})", "\n" <> helper("write_row(#{handed})", write)}

  # An accessor is an export, as a table's module offers its reads and
  # writes to the rest of a program.
  defp spell(:accessors, %{read: {read_handed, read}, write: {write_handed, write}}) do
    {"read_row(#{read_handed})", "write_row(#{write_handed})",
     "\n  def read_row(#{read_handed}), do: #{read}\n" <>
       "  def write_row(#{write_handed}), do: #{write}\n"}
  end

  defp helper(head, expression), do: Scenarios.helper(:helper_works, head, expression)

  # Each harm: the deciding read and the plain write (what a helper is
  # handed, and the expression), the planted functions around them, and
  # the repaired ones.
  defp harm(:clobber, t, _low) do
    %{
      start:
        "  use GenServer\n" <>
          "  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)\n" <>
          "  def init(state) do\n    :ets.new(#{t}, [:named_table, :public, :set])\n    {:ok, state}\n  end\n\n",
      read: {"key", ":ets.member(#{t}, key)"},
      write: {"key", ":ets.insert(#{t}, {key, 1})"},
      planted: fn pre, read, write ->
        """
          def hit(key) do
        #{pre}    if #{read} do
              :ets.update_counter(#{t}, key, {2, 1})
            else
              #{write}
            end

            :ok
          end
        """
      end,
      repaired: fn pre ->
        """
          def hit(key) do
        #{pre}    :ets.update_counter(#{t}, key, {2, 1}, {key, 0})
            :ok
          end
        """
      end
    }
  end

  defp harm(:clobber_default, t, _low) do
    count = "  def hit(key), do: :ets.update_counter(#{t}, key, {2, 1}, {key, 0})\n"

    %{
      read: {"key", ":ets.lookup(#{t}, key)"},
      write: {"key", ":ets.insert(#{t}, {key, 0})"},
      planted: fn pre, read, write ->
        """
          def ensure(key) do
        #{pre}    case #{read} do
              [] -> #{write}
              _ -> :ok
            end

            :ok
          end

        """ <> count
      end,
      repaired: fn pre ->
        """
          def ensure(key) do
        #{pre}    :ets.insert_new(#{t}, {key, 0})
            :ok
          end

        """ <> count
      end
    }
  end

  defp harm(:clobber_array, t, _low) do
    hit = fn pre, read, write ->
      """
        def hit(key, scale) do
      #{pre}    full_key = {key, window(scale)}

          case #{read} do
            [{_, counter}] ->
              :atomics.add_get(counter, 1, 1)

            [] ->
              #{write}
              hit(key, scale)
          end
        end

        def window(scale), do: div(System.system_time(:millisecond), scale)
      """
    end

    made = "{full_key, :atomics.new(1, signed: false)}"
    read = ":ets.lookup(#{t}, full_key)"

    %{
      read: {"full_key", read},
      write: {"full_key", ":ets.insert(#{t}, #{made})"},
      planted: hit,
      repaired: &hit.(&1, read, ":ets.insert_new(#{t}, #{made})")
    }
  end

  defp harm(:guarded, t, _low) do
    %{
      read: {"key", ":ets.lookup(#{t}, key)"},
      write: {"key, serial", ":ets.insert(#{t}, {key, serial})"},
      planted: fn pre, read, write ->
        """
          def put(key, serial) do
        #{pre}    case #{read} do
              [{^key, current}] when current >= serial ->
                :ok

              _ ->
                #{write}
                :ok
            end
          end
        """
      end,
      # The comparison made by the table, in the one operation that writes.
      repaired: fn pre ->
        """
          def put(key, serial) do
        #{pre}    if not :ets.insert_new(#{t}, {key, serial}) do
              older = [{{key, :"$1"}, [{:<, :"$1", serial}], [{{{:const, key}, serial}}]}]
              :ets.select_replace(#{t}, older)
            end

            :ok
          end
        """
      end
    }
  end

  defp harm(:marks_and_sends, t, low) do
    %{
      read: {"key", ":ets.lookup(#{t}, key)"},
      write: {"key", ":ets.insert(#{t}, {key, true})"},
      planted: fn pre, read, write ->
        """
          def handle(key, payload) do
        #{pre}    case #{read} do
              [] ->
                #{write}
                send(:mailer_#{low}, {:charge, payload})
                :ok

              _ ->
                :ok
            end
          end
        """
      end,
      repaired: fn pre ->
        """
          def handle(key, payload) do
        #{pre}    if :ets.insert_new(#{t}, {key, true}) do
              send(:mailer_#{low}, {:charge, payload})
            end

            :ok
          end
        """
      end
    }
  end

  defp harm(:finds_and_sends, t, _low) do
    put = "  def put(key, owner), do: :ets.insert(#{t}, {key, owner})\n\n"

    check = fn pre, read, delete ->
      """
        def check(key) do
      #{pre}    case #{read} do
            [{_key, owner}] ->
      #{delete}        send(owner, {:passed, key})
              :ok

            [] ->
              :not_found
          end
        end
      """
    end

    %{
      read: {"key", ":ets.lookup(#{t}, key)"},
      write: {"key", ":ets.delete(#{t}, key)"},
      planted: fn pre, read, write -> put <> check.(pre, read, "        #{write}\n") end,
      repaired: fn pre -> put <> check.(pre, ":ets.take(#{t}, key)", "") end
    }
  end

  defp harm(:finds_and_stops, t, low) do
    register = "  def register(key, pid), do: :ets.insert(#{t}, {key, pid})\n\n"

    stop = fn pre, read, delete ->
      """
        def stop(key) do
      #{pre}    case #{read} do
            [] ->
              :ok

            [_] ->
              :ok = Supervisor.terminate_child(:pool_#{low}, key)
      #{delete}        :ok
          end
        end
      """
    end

    %{
      read: {"key", ":ets.lookup(#{t}, key)"},
      write: {"key", ":ets.delete(#{t}, key)"},
      planted: fn pre, read, write -> register <> stop.(pre, read, "        #{write}\n") end,
      repaired: fn pre -> register <> stop.(pre, ":ets.take(#{t}, key)", "") end
    }
  end

  defp harm(:hands_to_helper, t, low) do
    hooks = ":hooks_#{low}"

    around = fn stop ->
      """
        def start do
          :ets.new(#{t}, [:named_table, :public])
          :ets.new(#{hooks}, [:named_table, :public])
        end

        def start_module(key, hooks) do
          Enum.each(hooks, &:ets.insert(#{hooks}, {&1, key}))
          :ets.insert(#{t}, {key, hooks})
        end

      """ <>
        stop <>
        """

          defp del_hooks(hooks) do
            :ok = Enum.each(hooks, fn hook -> :ets.delete(#{hooks}, hook) end)
          end
        """
    end

    stop = fn pre, read, delete ->
      """
        def stop_module(key) do
      #{pre}    case #{read} do
            [{^key, hooks}] ->
              del_hooks(hooks)
      #{delete}
            [] ->
              :ok
          end
        end
      """
    end

    %{
      start: "",
      read: {"key", ":ets.lookup(#{t}, key)"},
      write: {"key", ":ets.delete(#{t}, key)"},
      planted: fn pre, read, write -> around.(stop.(pre, read, "        #{write}\n")) end,
      repaired: fn pre -> around.(stop.(pre, ":ets.take(#{t}, key)", "")) end
    }
  end

  defp harm(minted, t, _low) when minted in [:minted, :minted_helper] do
    {mint, minter} =
      case minted do
        :minted ->
          {"Base.encode64(:crypto.strong_rand_bytes(16))", ""}

        :minted_helper ->
          {"new_id()", "\n  defp new_id, do: {:id, System.unique_integer([:positive])}\n"}
      end

    %{
      read: {"key", ":ets.lookup(#{t}, key)"},
      write: {"key, token", ":ets.insert(#{t}, {key, token})"},
      planted: fn pre, read, write ->
        """
          def token(key) do
        #{pre}    case #{read} do
              [{^key, token}] ->
                token

              [] ->
                token = #{mint}
                #{write}
                token
            end
          end
        """ <> minter
      end,
      # The loser hands out the winner's value.
      repaired: fn pre ->
        """
          def token(key) do
        #{pre}    token = #{mint}

            if :ets.insert_new(#{t}, {key, token}) do
              token
            else
              :ets.lookup_element(#{t}, key, 2)
            end
          end
        """ <> minter
      end
    }
  end

  defp harm(:state_delete, t, _low) do
    acquire = "  def acquire(key, owner), do: :ets.insert_new(#{t}, {key, owner})\n\n"

    %{
      read: {"key", ":ets.lookup(#{t}, key)"},
      write: {"key", ":ets.delete(#{t}, key)"},
      planted: fn pre, read, write ->
        acquire <>
          """
            def release(key, owner) do
          #{pre}    case #{read} do
                [{^key, ^owner}] -> #{write}
                _ -> false
              end
            end
          """
      end,
      repaired: fn pre ->
        acquire <>
          """
            def release(key, owner) do
          #{pre}    :ets.delete_object(#{t}, {key, owner})
            end
          """
      end
    }
  end

  defp harm(:take, t, _low) do
    put = "  def put(key, fun), do: :ets.insert(#{t}, {key, fun})\n\n"

    take = fn pre, read, delete ->
      """
        def take(key) do
      #{pre}    case #{read} do
            [{_key, fun}] ->
      #{delete}        {:ok, fun}

            [] ->
              :error
          end
        end
      """
    end

    %{
      read: {"key", ":ets.lookup(#{t}, key)"},
      write: {"key", ":ets.delete(#{t}, key)"},
      planted: fn pre, read, write -> put <> take.(pre, read, "        #{write}\n") end,
      repaired: fn pre -> put <> take.(pre, ":ets.take(#{t}, key)", "") end
    }
  end

  # A cache beside its source. Repaired, only the function that changes
  # the source writes the row, after the source: a reader that misses
  # answers from the source and writes nothing.
  defp harm(stale, t, low) when stale in @stale do
    store = ":settings_#{low}"

    {source, loader} =
      case stale do
        :stale_helper ->
          {"value = load(key)", "\n  defp load(key), do: File.read!(\"/etc/#{low}/\#{key}\")\n"}

        _mnesia ->
          {"[{#{store}, ^key, value}] = :mnesia.dirty_read(#{store}, key)",
           "\n  # Mnesia is no application of the program this module is compiled in.\n" <>
             "  @compile {:no_warn_undefined, :mnesia}\n"}
      end

    get = fn pre, read, fill ->
      """
        def get(key) do
      #{pre}    case #{read} do
            [{^key, value}] ->
              value

            [] ->
              #{source}
      #{fill}        value
          end
        end

      """
    end

    change = fn planted? ->
      case {stale, planted?} do
        {:stale_helper, true} ->
          "  def changed(key), do: :ets.delete(#{t}, key)\n"

        {:stale_helper, false} ->
          "  def changed(key), do: :ets.insert(#{t}, {key, load(key)})\n"

        {:stale_store, true} ->
          "  def update(key, value) do\n    :mnesia.dirty_write({#{store}, key, value})\n    :ets.delete(#{t}, key)\n  end\n"

        _writes_the_row ->
          "  def update(key, value) do\n    :mnesia.dirty_write({#{store}, key, value})\n    :ets.insert(#{t}, {key, value})\n  end\n"
      end
    end

    read = ":ets.lookup(#{t}, key)"

    %{
      read: {"key", read},
      write: {"key, value", ":ets.insert(#{t}, {key, value})"},
      planted: fn pre, read, write ->
        get.(pre, read, "        #{write}\n") <> change.(true) <> loader
      end,
      repaired: fn pre -> get.(pre, read, "") <> change.(false) <> loader end
    }
  end
end
