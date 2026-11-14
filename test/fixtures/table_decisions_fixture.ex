defmodule Argus.Test.Fixtures.TableDecisions do
  @moduledoc """
  One small module for each decision about the tables of calls: code
  that the decision changes the reading of, and beside it code whose
  reading it must leave alone.
  """

  defmodule Reraises do
    @moduledoc """
    A handler that raises again what it caught: with `error/3`, which
    the table counts as it counts `error/1`; and a handler that answers
    instead, which is a catch.
    """

    @doc "Raises the reason again, with the arguments."
    @spec with_arguments(String.t()) :: integer()
    def with_arguments(text) do
      String.to_integer(text)
    catch
      :error, reason -> :erlang.error(reason, [text], [])
    end

    @doc "Raises the reason again."
    @spec plain(String.t()) :: integer()
    def plain(text) do
      String.to_integer(text)
    catch
      :error, reason -> :erlang.error(reason)
    end

    @doc "Answers a default: the error is caught here."
    @spec swallowed(String.t()) :: integer()
    def swallowed(text) do
      String.to_integer(text)
    catch
      :error, _reason -> 0
    end
  end
end
