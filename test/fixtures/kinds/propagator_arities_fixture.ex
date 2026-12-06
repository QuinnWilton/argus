defmodule Argus.Test.Fixtures.Kinds.PropagatorArities do
  @moduledoc """
  Calls whose result carries an argument's data, at the arities and
  under the modules their tables' other rows do not name: a padded
  `:lists.zip/3`, `Stream.into/2,3`, `Keyword.new/1`,
  `Keyword.put_new/3`, `Keyword.merge/3`, `Keyword.update/4`,
  `struct/1` and `struct!/1`. Each action of a controller makes an atom
  of what its call answers. `:erlang.binary_to_list/3` is a function of
  its arguments alone, as `binary_to_list/1` is.
  """

  defmodule Carried do
    @moduledoc "Reported as fed by the request: its parameter reaches the atom through the call."

    @behaviour Plug

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, opts), do: action(conn, opts)

    def action(%{private: %{phoenix_action: name}} = conn, _opts),
      do: apply(__MODULE__, name, [conn, conn.params])

    def zip_first(_conn, %{"names" => names}),
      do: :lists.zip(names, [1, 2], :trim) |> hd() |> elem(0) |> String.to_atom()

    def zip_second(_conn, %{"names" => names}),
      do: :lists.zip([1, 2], names, :trim) |> hd() |> elem(1) |> String.to_atom()

    def zip_padding(_conn, %{"name" => name}),
      do: :lists.zip([1, 2], [], {:pad, {0, name}}) |> hd() |> elem(1) |> String.to_atom()

    def stream_into(_conn, %{"names" => names}),
      do: names |> Stream.into(MapSet.new()) |> Enum.at(0) |> String.to_atom()

    def stream_into_mapped(_conn, %{"names" => names}),
      do: names |> Stream.into(MapSet.new(), &byte_size/1) |> Enum.at(0) |> String.to_atom()

    def keyword_new(_conn, %{"pairs" => pairs}),
      do: pairs |> Keyword.new() |> Keyword.fetch!(:name) |> String.to_atom()

    def put_new_into(_conn, %{"options" => options}),
      do: options |> Keyword.put_new(:name, "fixed") |> Keyword.fetch!(:name) |> String.to_atom()

    def put_new_value(_conn, %{"name" => name}),
      do: [] |> Keyword.put_new(:name, name) |> Keyword.fetch!(:name) |> String.to_atom()

    def merge_left(_conn, %{"options" => options}) do
      options
      |> Keyword.merge([name: "fixed"], fn _key, left, _right -> left end)
      |> Keyword.fetch!(:name)
      |> String.to_atom()
    end

    def merge_right(_conn, %{"options" => options}) do
      [name: "fixed"]
      |> Keyword.merge(options, fn _key, _left, right -> right end)
      |> Keyword.fetch!(:name)
      |> String.to_atom()
    end

    def update_in(_conn, %{"options" => options}) do
      options
      |> Keyword.update(:name, "fixed", &String.trim/1)
      |> Keyword.fetch!(:name)
      |> String.to_atom()
    end

    def update_default(_conn, %{"name" => name}) do
      []
      |> Keyword.update(:name, name, &String.trim/1)
      |> Keyword.fetch!(:name)
      |> String.to_atom()
    end

    def struct_of(_conn, %{"record" => record}),
      do: record |> struct() |> Map.fetch!(:name) |> String.to_atom()

    def struct_of!(_conn, %{"record" => record}),
      do: record |> struct!() |> Map.fetch!(:name) |> String.to_atom()
  end

  defmodule NotCarried do
    @moduledoc """
    Not fed by the request: its parameter is the key the call looks
    under or the collectable a stream is copied into, and the atom is
    made of the program's own words.
    """

    @behaviour Plug

    @names ["alpha", "beta"]

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, opts), do: action(conn, opts)

    def action(%{private: %{phoenix_action: name}} = conn, _opts),
      do: apply(__MODULE__, name, [conn, conn.params])

    def stream_into(_conn, %{"sink" => sink}),
      do: @names |> Stream.into(sink) |> Enum.at(0) |> String.to_atom()

    def put_new_key(_conn, %{"key" => key}) do
      [name: "fixed"]
      |> Keyword.put_new(key, "other")
      |> Keyword.fetch!(:name)
      |> String.to_atom()
    end

    def update_key(_conn, %{"key" => key}) do
      [name: "fixed"]
      |> Keyword.update(key, "other", &String.trim/1)
      |> Keyword.fetch!(:name)
      |> String.to_atom()
    end
  end

  defmodule SliceOfOpen do
    @moduledoc "Reported: a slice of whatever the caller hands is the caller's."
    def atom(name), do: name |> :erlang.binary_to_list(1, 3) |> List.to_atom()
  end

  defmodule SliceOfBounded do
    @moduledoc "Quiet: a slice of one of the words the guard lists is one of as many."
    def atom(name) when name in ["alpha", "beta"],
      do: name |> :erlang.binary_to_list(1, 3) |> List.to_atom()
  end
end
