defmodule Argus.Test.Fixtures.Kinds.SharedClaimShapes do
  @moduledoc """
  A cache read that finds nothing decides a write of the same key, and
  the answer tells the caller it has claimed it: two callers can both
  be told so. The check and the mark are helpers, and each module
  hands them the store and the key another way; in each the two are
  still one store and one key, and the claim is reported. Beside each
  is the same shape with the mark made under another key.
  """

  defmodule NormalizedByCaller do
    @moduledoc "The caller normalizes the key for each helper, which uses what it is handed."
    @compile {:no_warn_undefined, ConCache}

    def verify(cache, key) do
      with :ok <- unused(cache, normalize(key)), :ok <- mark(cache, normalize(key)) do
        {:ok, key}
      end
    end

    defp unused(cache, key) do
      case ConCache.get(cache, key) do
        nil -> :ok
        _ -> {:error, :already_used}
      end
    end

    defp mark(cache, key) do
      ConCache.put(cache, key, true)
      :ok
    end

    defp normalize(key), do: "claim:" <> String.downcase(key)
  end

  defmodule NormalizedApart do
    @moduledoc "Quiet: the caller normalizes the key one way for the check and another for the mark."
    @compile {:no_warn_undefined, ConCache}

    def verify(cache, key) do
      with :ok <- unused(cache, read_key(key)), :ok <- mark(cache, write_key(key)) do
        {:ok, key}
      end
    end

    defp unused(cache, key) do
      case ConCache.get(cache, key) do
        nil -> :ok
        _ -> {:error, :already_used}
      end
    end

    defp mark(cache, key) do
      ConCache.put(cache, key, true)
      :ok
    end

    defp read_key(key), do: "read:" <> key
    defp write_key(key), do: "write:" <> key
  end

  defmodule FixedKey do
    @moduledoc "Each helper normalizes a key it spells itself."
    @compile {:no_warn_undefined, ConCache}

    def verify(cache) do
      with :ok <- unused(cache), :ok <- mark(cache) do
        {:ok, :claimed}
      end
    end

    defp unused(cache) do
      case ConCache.get(cache, normalize("Leader")) do
        nil -> :ok
        _ -> {:error, :already_used}
      end
    end

    defp mark(cache) do
      ConCache.put(cache, normalize("Leader"), true)
      :ok
    end

    defp normalize(key), do: "claim:" <> String.downcase(key)
  end

  defmodule StoreInTuple do
    @moduledoc "The helpers take the cache out of a pair, which the caller spells."
    @compile {:no_warn_undefined, ConCache}

    @store {ConCache, :claims}

    def verify(key) do
      with :ok <- unused(@store, key), :ok <- mark(@store, key) do
        {:ok, key}
      end
    end

    defp unused({_module, cache}, key) do
      case ConCache.get(cache, key) do
        nil -> :ok
        _ -> {:error, :already_used}
      end
    end

    defp mark({_module, cache}, key) do
      ConCache.put(cache, key, true)
      :ok
    end
  end

  defmodule StoreInTupleHandedOn do
    @moduledoc "The same helpers, the pair handed on from the caller's own caller."
    @compile {:no_warn_undefined, ConCache}

    def verify(store, key) do
      with :ok <- unused(store, key), :ok <- mark(store, key) do
        {:ok, key}
      end
    end

    defp unused({_module, cache}, key) do
      case ConCache.get(cache, key) do
        nil -> :ok
        _ -> {:error, :already_used}
      end
    end

    defp mark({_module, cache}, key) do
      ConCache.put(cache, key, true)
      :ok
    end
  end

  defmodule VerdictThroughWrapper do
    @moduledoc "The claim is a private function's, and the export hands on what it decided."
    @compile {:no_warn_undefined, ConCache}

    def claim(cache, key) do
      case take(cache, key) do
        :ok -> {:ok, key}
        error -> error
      end
    end

    defp take(cache, key) do
      case ConCache.get(cache, key) do
        nil ->
          ConCache.put(cache, key, true)
          :ok

        _ ->
          {:error, :already_used}
      end
    end
  end

  defmodule VerdictDecidesACall do
    @moduledoc "The claim is a private function's, and its caller acts on what it decided."
    @compile {:no_warn_undefined, ConCache}

    def redeem(cache, key) do
      if take(cache, key) == :ok, do: credit(key)
      :done
    end

    defp credit(key) do
      :ok = GenServer.cast(self(), {:credit, key})
    end

    defp take(cache, key) do
      case ConCache.get(cache, key) do
        nil ->
          ConCache.put(cache, key, true)
          :ok

        _ ->
          {:error, :already_used}
      end
    end
  end

  defmodule StoreByOption do
    @moduledoc """
    The check and the mark each look the cache's name up in the options,
    through one forwarding helper: the same pure call of the same value
    and constants, and so one store.
    """
    @compile {:no_warn_undefined, ConCache}

    def claim(key, opts) do
      case ConCache.get(cache(opts), key) do
        nil ->
          ConCache.put(cache(opts), key, true)
          :ok

        _ ->
          {:error, :already_used}
      end
    end

    defp cache(opts), do: Keyword.get(opts, :name, :claims)
  end

  defmodule StoreByOtherOption do
    @moduledoc "Quiet: the check reads the cache named by one option, the mark by another."
    @compile {:no_warn_undefined, ConCache}

    def claim(key, opts) do
      case ConCache.get(Keyword.get(opts, :name, :claims), key) do
        nil ->
          ConCache.put(Keyword.get(opts, :archive, :claims), key, true)
          :ok

        _ ->
          {:error, :already_used}
      end
    end
  end
end
