defmodule Argus.Test.Fixtures.Kinds.FileReadOptions do
  @moduledoc """
  A file read whole with options (`:file.read_file/2`, and `File.read/2`
  and `File.read!/2` where Elixir has them) is the read its shorter
  arity is: the options say how the file is read, not which file. A
  file deleted with options (`:file.delete/2`) is a release as
  `:file.delete/1` is.
  """

  # Elixir 1.20 added the options to `File.read` and `File.read!`: an
  # older compiler has no such arity to check the calls against, which
  # is what each `no_warn_undefined` below is for.

  defmodule FixedPath do
    @moduledoc "Reported as a file at a fixed path: literals alone spell each path."
    @compile {:no_warn_undefined, [{File, :read, 2}, {File, :read!, 2}]}

    def erlang do
      case :file.read_file("/var/lib/app/cache.bin", [:raw]) do
        {:ok, bytes} -> :erlang.binary_to_term(bytes)
        {:error, _} -> nil
      end
    end

    def elixir do
      case File.read("/var/lib/app/state.bin", [:raw]) do
        {:ok, bytes} -> :erlang.binary_to_term(bytes)
        {:error, _} -> nil
      end
    end

    def raising, do: :erlang.binary_to_term(File.read!("/var/lib/app/index.bin", [:raw]))
  end

  defmodule NamedByCaller do
    @moduledoc "A caller's deserialization still: the caller names the file."
    @compile {:no_warn_undefined, [{File, :read!, 2}]}

    def erlang(path) do
      case :file.read_file(path, [:raw]) do
        {:ok, bytes} -> :erlang.binary_to_term(bytes)
        {:error, _} -> nil
      end
    end

    def raising(path), do: :erlang.binary_to_term(File.read!(path, [:raw]))
  end

  defmodule UploadRead do
    @moduledoc "Reported: an upload's file name is joined into the path each read is handed."
    @compile {:no_warn_undefined, [Phoenix.LiveView, {File, :read, 2}, {File, :read!, 2}]}

    def read(socket, base) do
      Phoenix.LiveView.consume_uploaded_entries(socket, :file, fn _meta, entry ->
        File.read(Path.join(base, entry.client_name), [:raw])
      end)
    end

    def read!(socket, base) do
      Phoenix.LiveView.consume_uploaded_entries(socket, :file, fn _meta, entry ->
        {:ok, File.read!(Path.join(base, entry.client_name), [:raw])}
      end)
    end
  end

  defmodule UploadReadByBasename do
    @moduledoc "Quiet: a bare file name stays under the directory it is joined to."
    @compile {:no_warn_undefined, [Phoenix.LiveView, {File, :read, 2}]}

    def read(socket, base) do
      Phoenix.LiveView.consume_uploaded_entries(socket, :file, fn _meta, entry ->
        File.read(Path.join(base, Path.basename(entry.client_name)), [:raw])
      end)
    end
  end

  defmodule DeletesQuietly do
    @moduledoc "A catch-all around the delete alone, with options and without, guards a release."

    def with_options(path) do
      try do
        :file.delete(path, [:raw])
      catch
        _, _ -> :ok
      end
    end

    def without(path) do
      try do
        :file.delete(path)
      catch
        _, _ -> :ok
      end
    end

    # A move releases nothing: the catch-all around it guards work.
    def moves(from, to) do
      try do
        :file.rename(from, to)
      catch
        _, _ -> :ok
      end
    end
  end
end
