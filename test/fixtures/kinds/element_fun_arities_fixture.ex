defmodule Argus.Test.Fixtures.Kinds.ElementFunArities do
  @moduledoc """
  The longer arities of `Enum.find`, `Enum.sort_by` and `Enum.group_by`
  run a fun on each element as the shorter ones do, with the fun at
  another position: a function handed there by name is called once for
  each element, and `Enum.group_by/3`'s keys are what its key fun
  returns.
  """

  defmodule ByName do
    @moduledoc "Reported: each call inflates every element."

    def first_inflated(archives), do: Enum.find(archives, nil, &:zlib.gunzip/1)
    def by_contents(archives), do: Enum.sort_by(archives, &:zlib.gunzip/1, :desc)
    def by_content(archives), do: Enum.group_by(archives, &:zlib.gunzip/1, &byte_size/1)
  end

  defmodule NotRunOnElements do
    @moduledoc """
    Quiet: `Enum.find/3`'s default is answered and never called, and
    the functions run on each element inflate nothing.
    """

    def first_or_inflater(archives), do: Enum.find(archives, &:zlib.gunzip/1, &is_function/1)
    def by_size(archives), do: Enum.sort_by(archives, &byte_size/1, :desc)
    def sizes(archives), do: Enum.group_by(archives, &byte_size/1, &byte_size/1)
  end

  defmodule Keys do
    @moduledoc """
    A controller that makes an atom of a key of what `Enum.group_by/3`
    answers: fed by the request where the key fun answers its
    parameter, and not where the key fun reads the parameter and
    answers the program's own words.
    """

    @behaviour Plug

    @rows ["alpha", "beta"]

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, opts), do: action(conn, opts)

    def action(%{private: %{phoenix_action: name}} = conn, _opts),
      do: apply(__MODULE__, name, [conn, conn.params])

    def of_request(_conn, %{"name" => name}) do
      @rows
      |> Enum.group_by(fn _row -> name end, &byte_size/1)
      |> Map.keys()
      |> hd()
      |> String.to_atom()
    end

    def of_program(_conn, %{"name" => name}) do
      @rows
      |> Enum.group_by(fn row -> if(row == name, do: "own", else: "other") end, &byte_size/1)
      |> Map.keys()
      |> hd()
      |> String.to_atom()
    end
  end
end
