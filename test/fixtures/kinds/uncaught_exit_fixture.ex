defmodule Argus.Test.Fixtures.Kinds.UncaughtExit do
  @moduledoc """
  A call whose exit most of its sites catch, and one site that every way
  in guards for another class. Distilled from Sequin, where one helper's
  `GenServer.call` sits under callers' `rescue` clauses while the other
  sites catch the exit.
  """

  defmodule CallersRescue do
    @moduledoc """
    Reported: three sites catch the call's exit; the fourth is in a
    private helper whose only caller's try takes errors alone.
    """
    def a(key) do
      GenServer.call(:uncaught_exit_registry, {:get, key, 1})
    catch
      :exit, _ -> nil
    end

    def b(key) do
      GenServer.call(:uncaught_exit_registry, {:get, key, 2})
    catch
      :exit, _ -> nil
    end

    def c(key) do
      GenServer.call(:uncaught_exit_registry, {:get, key, 3})
    catch
      :exit, _ -> nil
    end

    def d(key) do
      {:ok, fetch(key)}
    rescue
      ArgumentError -> nil
    end

    defp fetch(key), do: GenServer.call(:uncaught_exit_registry, {:get, key, 4})
  end

  defmodule CallersCatch do
    @moduledoc "Quiet: the same four sites, the helper's caller catching the exit."
    def a(key) do
      GenServer.call(:caught_exit_registry, {:get, key, 1})
    catch
      :exit, _ -> nil
    end

    def b(key) do
      GenServer.call(:caught_exit_registry, {:get, key, 2})
    catch
      :exit, _ -> nil
    end

    def c(key) do
      GenServer.call(:caught_exit_registry, {:get, key, 3})
    catch
      :exit, _ -> nil
    end

    def d(key) do
      {:ok, fetch(key)}
    catch
      :exit, _ -> nil
    end

    defp fetch(key), do: GenServer.call(:caught_exit_registry, {:get, key, 4})
  end
end
