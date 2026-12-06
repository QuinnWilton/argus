defmodule Argus.Test.Scenarios.Races.RecordPair do
  @moduledoc """
  The `record_pair` class of the races scenarios
  (`Argus.Test.Scenarios.Races`): a dirty read of a Mnesia record that
  decides a dirty write of it, once for each harm two processes that
  both read first can do, and repaired by what serializes the pair: a
  transaction, or a cluster lock every writer of the table takes.
  """

  alias Argus.Test.Scenarios

  @doc "The shape knobs, plainest first."
  @spec shapes() :: keyword([term()])
  def shapes do
    [
      # What the second of two writers breaks: an increment, a claim
      # both make, a newer value a guard let through, a second record
      # under a value a search found free, a charge made twice, a
      # record's count, an owner told twice, a record taken twice, a
      # default written over a count.
      harm: [
        :lost_update,
        :claim,
        :guarded,
        :unique,
        :decides_more,
        :delete_counted,
        :delete_sends,
        :delete_takes,
        :fill
      ],
      # The dirty read of a table and a key, of a `{table, key}`, or
      # the plain operations inside a dirty activity.
      form: [:read_2, :read_1, :activity],
      # Any caller's process runs the pair, or one server does while
      # another module's function writes the table.
      runner: [:api, :owner_and_rival],
      repair: [:transaction, :global_lock]
    ]
  end

  @doc "What the planted module must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{harm: harm, form: form}) do
    kind =
      case harm do
        :unique -> "unique"
        :fill -> "fill"
        _other -> "write"
      end

    %{
      analysis: :races,
      kind: "mnesia_check_then_act/" <> kind,
      family: "mnesia_check_then_act",
      # An activity's pair is in its fun, which the compiler names.
      function: if(form == :activity, do: :any, else: function(harm))
    }
  end

  defp function(:lost_update), do: {:bump, 1}
  defp function(:claim), do: {:claim, 1}
  defp function(:guarded), do: {:record, 2}
  defp function(:unique), do: {:register, 2}
  defp function(:decides_more), do: {:charge_once, 2}
  defp function(:delete_counted), do: {:fetch, 2}
  defp function(:delete_sends), do: {:check, 1}
  defp function(:delete_takes), do: {:take, 1}
  defp function(:fill), do: {:get, 1}

  @doc "The module's body, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(k, planted?, tag) do
    low = String.downcase(tag)
    t = ":records_#{low}"
    # What the operations run in: the planted form, a transaction in its
    # place, or the planted form under the lock.
    modes =
      cond do
        planted? -> [k.form]
        k.repair == :transaction -> [:transaction]
        k.repair == :global_lock -> [k.form, :global_lock]
      end

    ops = ops(hd(modes), t)
    harm = harm(k.harm, t, low)
    pre = Scenarios.pre(k)
    run = fn block, lock -> Enum.reduce(modes, block, &wrap(&1, t, lock, &2)) end

    functions =
      for {function, index} <- Enum.with_index(harm.functions), into: "" do
        own = if index == 0, do: pre, else: ""
        define(function, k.runner, own <> run.(function.block.(ops), function.lock))
      end

    reset = run.("    #{ops.write.(harm.blank)}\n", "key")
    # Mnesia is no application of the program the module is compiled in.
    "  @compile {:no_warn_undefined, :mnesia}\n" <>
      server(k.runner, harm, reset) <> functions <> Map.get(harm, :rest, "")
  end

  # How each operation is spelled: dirty, or plain inside an activity or
  # a transaction.
  defp ops(plain, t) when plain in [:activity, :transaction] do
    %{
      read: &":mnesia.read(#{t}, #{&1})",
      index: &":mnesia.index_read(#{t}, #{&1}, #{&2})",
      write: &":mnesia.write(#{&1})",
      delete: &":mnesia.delete({#{t}, #{&1}})"
    }
  end

  defp ops(dirty, t) when dirty in [:read_2, :read_1] do
    %{
      read:
        if(dirty == :read_2,
          do: &":mnesia.dirty_read(#{t}, #{&1})",
          else: &":mnesia.dirty_read({#{t}, #{&1}})"
        ),
      index: &":mnesia.dirty_index_read(#{t}, #{&1}, #{&2})",
      write: &":mnesia.dirty_write(#{&1})",
      delete: &":mnesia.dirty_delete({#{t}, #{&1}})"
    }
  end

  # A function's statements as they stand, or inside what the mode runs
  # them in.
  defp wrap(dirty, _t, _lock, block) when dirty in [:read_2, :read_1], do: block

  defp wrap(mode, t, lock, block) do
    open =
      case mode do
        :activity -> ":mnesia.async_dirty(fn ->"
        :transaction -> ":mnesia.transaction(fn ->"
        :global_lock -> ":global.trans({{#{t}, #{lock}}, self()}, fn ->"
      end

    "    #{open}\n#{indent(block)}    end)\n"
  end

  defp indent(block) do
    block
    |> String.split("\n")
    |> Enum.map_join("\n", fn
      "" -> ""
      line -> "  " <> line
    end)
  end

  # Under a server the pair's function is the server's own, asked for
  # through a call; the others stay any process's.
  defp define(%{name: name, params: params} = function, runner, statements) do
    private? =
      Map.get(function, :private?, false) or (runner == :owner_and_rival and function.main?)

    def_ = if private?, do: "defp", else: "def"
    "  #{def_} #{name}(#{params}) do\n#{statements}  end\n\n"
  end

  defp server(:api, _harm, _reset), do: ""

  defp server(:owner_and_rival, harm, reset) do
    %{name: name, params: params} = Enum.find(harm.functions, & &1.main?)

    "  use GenServer\n" <>
      "  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)\n" <>
      "  def init(state), do: {:ok, state}\n\n" <>
      "  def handle_call({:#{name}, #{params}}, _from, state), do: {:reply, #{name}(#{params}), state}\n\n" <>
      "  defmodule Rival do\n    @compile {:no_warn_undefined, :mnesia}\n    def reset(key) do\n" <>
      indent(reset) <> "    end\n  end\n\n"
  end

  # Each harm: its functions (the first holds the pair; `main?` is the
  # one a server runs), the record a rival writes, and what stands
  # beside them.
  defp harm(:lost_update, t, _low) do
    %{
      blank: "{#{t}, key, 0}",
      functions: [
        %{
          name: "bump",
          params: "key",
          lock: "key",
          main?: true,
          block: fn ops ->
            """
                n =
                  case #{ops.read.("key")} do
                    [] -> 0
                    [{#{t}, ^key, n}] -> n
                  end

                #{ops.write.("{#{t}, key, n + 1}")}
            """
          end
        }
      ]
    }
  end

  defp harm(:claim, t, _low) do
    %{
      blank: "{#{t}, key, :none}",
      functions: [
        %{
          name: "claim",
          params: "key",
          lock: "key",
          main?: true,
          block: fn ops ->
            """
                case #{ops.read.("key")} do
                  [] ->
                    #{ops.write.("{#{t}, key, :mine}")}
                    :ok

                  _ ->
                    {:error, :taken}
                end
            """
          end
        }
      ]
    }
  end

  defp harm(:guarded, t, _low) do
    %{
      blank: "{#{t}, key, 0}",
      functions: [
        %{
          name: "record",
          params: "key, serial",
          lock: "key",
          main?: true,
          block: fn ops ->
            """
                case #{ops.read.("key")} do
                  [{#{t}, ^key, current}] when current >= serial -> :ok
                  _ -> #{ops.write.("{#{t}, key, serial}")}
                end

                :ok
            """
          end
        }
      ]
    }
  end

  defp harm(:unique, t, _low) do
    %{
      blank: "{#{t}, key, :none}",
      functions: [
        %{
          name: "register",
          params: "email, id",
          lock: "email",
          main?: true,
          block: fn ops ->
            """
                case #{ops.index.("email", ":email")} do
                  [] -> #{ops.write.("{#{t}, id, email}")}
                  _ -> {:error, :taken}
                end
            """
          end
        }
      ]
    }
  end

  defp harm(:decides_more, t, low) do
    %{
      blank: "{#{t}, key, false}",
      functions: [
        %{
          name: "charge_once",
          params: "key, payload",
          lock: "key",
          main?: false,
          private?: true,
          block: fn ops ->
            """
                case #{ops.read.("key")} do
                  [] ->
                    #{ops.write.("{#{t}, key, true}")}
                    #{ops.write.("{:charges_#{low}, make_ref(), key, payload}")}

                  _ ->
                    :skip
                end
            """
          end
        },
        %{
          name: "handle",
          params: "key, payload",
          lock: "key",
          main?: true,
          block: fn _ops -> "    charge_once(key, payload)\n    :ok\n" end
        }
      ]
    }
  end

  defp harm(:delete_counted, t, _low) do
    %{
      blank: "{#{t}, key, 0, 0}",
      functions: [
        %{
          name: "fetch",
          params: "key, now",
          lock: "key",
          main?: true,
          block: fn ops ->
            """
                case #{ops.read.("key")} do
                  [{#{t}, ^key, _count, expires}] when expires > now -> :ok
                  [_expired] -> #{ops.delete.("key")}
                  [] -> :none
                end
            """
          end
        },
        %{
          name: "use",
          params: "key, expires",
          lock: "key",
          main?: false,
          block: fn ops ->
            """
                case #{ops.read.("key")} do
                  [{#{t}, ^key, count, kept}] -> #{ops.write.("{#{t}, key, count + 1, kept}")}
                  [] -> #{ops.write.("{#{t}, key, 1, expires}")}
                end
            """
          end
        }
      ]
    }
  end

  defp harm(:delete_sends, t, _low) do
    %{
      blank: "{#{t}, key, self()}",
      rest: "  defp notify(owner, key), do: send(owner, {:passed, key})\n",
      functions: [
        %{
          name: "check",
          params: "key",
          lock: "key",
          main?: true,
          block: fn ops ->
            """
                case #{ops.read.("key")} do
                  [{#{t}, ^key, owner}] ->
                    #{ops.delete.("key")}
                    notify(owner, key)
                    :ok

                  [] ->
                    :not_found
                end
            """
          end
        },
        %{
          name: "put",
          params: "key, owner",
          lock: "key",
          main?: false,
          block: fn ops -> "    #{ops.write.("{#{t}, key, owner}")}\n" end
        }
      ]
    }
  end

  defp harm(:delete_takes, t, _low) do
    %{
      blank: "{#{t}, key, :none}",
      functions: [
        %{
          name: "take",
          params: "key",
          lock: "key",
          main?: true,
          block: fn ops ->
            """
                case #{ops.read.("key")} do
                  [{#{t}, _key, job}] ->
                    #{ops.delete.("key")}
                    {:ok, job}

                  [] ->
                    :error
                end
            """
          end
        }
      ]
    }
  end

  defp harm(:fill, t, _low) do
    %{
      blank: "{#{t}, key, 0}",
      functions: [
        %{
          name: "get",
          params: "key",
          lock: "key",
          main?: true,
          block: fn ops ->
            """
                case #{ops.read.("key")} do
                  [] ->
                    #{ops.write.("{#{t}, key, 1}")}
                    1

                  [record] ->
                    elem(record, 2)
                end
            """
          end
        },
        %{
          name: "bump",
          params: "key",
          lock: "key",
          main?: false,
          block: fn ops ->
            """
                [record] = #{ops.read.("key")}
                #{ops.write.("put_elem(record, 2, elem(record, 2) + 1)")}
            """
          end
        }
      ]
    }
  end
end
