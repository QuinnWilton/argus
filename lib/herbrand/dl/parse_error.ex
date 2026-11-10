defmodule Herbrand.Dl.ParseError do
  @moduledoc """
  A Datalog source that does not parse: where (the file, and a one-based
  line and column) and why.

  `file` is `nil` only for text that was given without a name.
  """

  defexception [:file, :line, :column, :message]

  @type t :: %__MODULE__{
          file: Path.t() | nil,
          line: pos_integer(),
          column: pos_integer(),
          message: String.t()
        }

  @impl true
  def exception(fields) do
    %__MODULE__{
      file: Keyword.get(fields, :file),
      line: Keyword.fetch!(fields, :line),
      column: Keyword.fetch!(fields, :column),
      message: Keyword.fetch!(fields, :message)
    }
  end

  @impl true
  def message(%__MODULE__{file: file, line: line, column: column, message: message}) do
    "#{file || "nofile"}:#{line}:#{column}: #{message}"
  end
end
