defmodule Argus.Test.Fixtures.Kinds.Performance do
  @moduledoc """
  Loops whose cost grows with their data or their process's life, each
  beside the nearest one that does not: a list a loop appends to, and a
  receive loop that grows the stack.
  """

  defmodule AppendsInRecursion do
    @moduledoc "Appends to the list it hands itself."
    def collect([], acc), do: acc
    def collect([h | t], acc), do: collect(t, acc ++ [h])
  end

  defmodule PrependsInRecursion do
    @moduledoc "Prepends, and reverses once."
    def collect([], acc), do: Enum.reverse(acc)
    def collect([h | t], acc), do: collect(t, [h | acc])
  end

  defmodule AppendsToItsAnswer do
    @moduledoc "Appends to what its own call answered."
    def reversed([]), do: []
    def reversed([h | t]), do: reversed(t) ++ [h]
  end

  defmodule AppendsToItsBase do
    @moduledoc "Appends once to what its base clause answers: no loop."
    def images(source, []), do: [source]
    def images(source, [item | _]), do: images(source, []) ++ [item]
  end

  defmodule AppendsToAShape do
    @moduledoc "Appends to a list it matches by its length: the next call lands on a clause that does not call again."
    def set([_, key, value, expires]), do: {key, value, expires}
    def set([_, key, value] = args) when is_binary(key), do: set(args ++ [value])
  end

  defmodule AppendsInReduce do
    @moduledoc "A fold's fun appends to the accumulator."
    def squares(list), do: Enum.reduce(list, [], fn x, acc -> acc ++ [x * x] end)
  end

  defmodule AppendsOverFields do
    @moduledoc "Folds over a struct's fields: the list is no longer than the struct."
    defstruct [:subtitles, :thumbnails]

    def options(profile) do
      Enum.reduce(Map.from_struct(profile), [], fn
        {:subtitles, true}, acc -> acc ++ [:write_subs]
        {:thumbnails, true}, acc -> acc ++ [:write_thumbnail]
        _field, acc -> acc
      end)
    end
  end

  defmodule AppendsOverAttribute do
    @moduledoc "Folds over a module attribute's list."
    @methods [:totp, :backup_codes]
    def enabled(settings),
      do: Enum.reduce(@methods, [], &if(settings[&1], do: &2 ++ [&1], else: &2))
  end

  defmodule Methods do
    @moduledoc "Answers a constant list."
    def all, do: [:totp, :backup_codes]
  end

  defmodule AppendsOverConstant do
    @moduledoc "Folds over another module's constant list."
    def enabled(settings),
      do: Enum.reduce(Methods.all(), [], &if(settings[&1], do: &2 ++ [&1], else: &2))
  end

  defmodule AppendsOnceInReduce do
    @moduledoc "A fold's fun appends a fixed prefix to each element, not to the accumulator."
    def prefixed(list, prefix),
      do: Enum.reduce(list, [], fn x, acc -> [prefix ++ [x] | acc] end)
  end

  defmodule IndexesInRecursion do
    @moduledoc "Reads its list by position as it counts, and checks its length each step."
    def sum(list, i, acc) when i < length(list), do: sum(list, i + 1, acc + Enum.at(list, i))
    def sum(_list, _i, acc), do: acc
  end

  defmodule IndexesInFold do
    @moduledoc "Reads a list it captured by position from a fun `Enum.map/2` runs."
    def pairs(list), do: Enum.map(0..(length(list) - 2)//1, fn i -> {Enum.at(list, i), i} end)
  end

  defmodule WalksWithHead do
    @moduledoc "Walks its list by its head: no read by position."
    def sum([head | tail], acc), do: sum(tail, acc + head)
    def sum([], acc), do: acc
  end

  defmodule IndexesItsElement do
    @moduledoc "Reads each element by position: the element changes on each step."
    def firsts(rows), do: Enum.map(rows, fn row -> Enum.at(row, 0) end)
  end

  defmodule DropsAsItGoes do
    @moduledoc "Reads the head of a list it shortens on each step."
    def heads([]), do: []
    def heads(list), do: [Enum.at(list, 0) | heads(Enum.drop(list, 1))]
  end

  defmodule ReceivesInTry do
    @moduledoc "Loops from inside a try: the call is not the last thing the function does."
    def loop(state) do
      receive do
        {:work, x} ->
          try do
            loop([x | state])
          rescue
            _ -> loop(state)
          end
      end
    end
  end

  defmodule PollsAgainBeforeAnswering do
    @moduledoc "Calls itself on an empty mailbox to compare its answer: each empty poll leaves a frame (ash's `Ash.Tracer.Simple` before 3.40.1)."
    def gather(done, pending) do
      receive do
        {:item, item} -> gather([item | done], pending)
      after
        0 ->
          if pending == [] do
            {done, []}
          else
            case gather(done, pending) do
              {^done, ^pending} -> {done, pending}
              {done, pending} -> gather(done, pending)
            end
          end
      end
    end
  end

  defmodule ReceivesInTail do
    @moduledoc "Loops as the last thing it does."
    def loop(state) do
      receive do
        {:work, x} -> loop([x | state])
        {:stop, from} -> send(from, state)
      end
    end
  end
end
