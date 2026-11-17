defmodule Herbrand.Name do
  @moduledoc false

  # What a name is found by. Relations, types, fields and constructors
  # are matched without regard to case, so each is looked up by its name
  # in lower case, and this is the one place that says so.

  @doc """
  The key of a name: the name in lower case. Nearly every name is
  written in lower case already, and is its own key without a copy.
  """
  @spec key(String.t()) :: String.t()
  def key(name) when is_binary(name), do: if(lower?(name), do: name, else: String.downcase(name))

  # Whether a name is ASCII with no capital, so that it is its own key.
  defp lower?(<<char, rest::binary>>) when char < ?A or (char > ?Z and char < 128),
    do: lower?(rest)

  defp lower?(<<>>), do: true
  defp lower?(_capital_or_wider), do: false

  @doc "The last part of a dotted name: an instance's relation without its instances."
  @spec local(String.t()) :: String.t()
  def local(name) when is_binary(name), do: name |> String.split(".") |> List.last()
end
