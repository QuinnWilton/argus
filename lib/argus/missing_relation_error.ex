defmodule Argus.MissingRelationError do
  @moduledoc """
  A relation's file a reader needs is not there.

  Every writer of a relation file leaves one for each relation it is
  responsible for, empty when the relation has no rows:
  `Argus.Pipeline.run/3` for every schema relation, an engine for every
  relation a program outputs, a kept solve for each file its manifest
  names. So an absent file is never an empty relation. It is a
  directory changed under its reader, or one that is not what the
  reader was handed, and a reader that took it for no rows would drop
  findings without a word. This error names the file and the relation
  instead.

  The query graph has no directory to find a file missing from, and
  the same hole: a program that reads an input which is neither a
  relation of `Argus.Schema` nor one a stage publishes (`Argus.Staged`)
  reads what nothing writes. That is this error too, with the reason
  `:unwritten` and the file the program would read (`Argus.Graph.Solve`).

  Returned as `{:error, %Argus.MissingRelationError{}}` where a reader
  answers with tagged tuples, raised where it answers with a value.
  """

  defexception [:relation, :path, :reason]

  @typedoc """
  The relation (its name, as its file is named), the file, and why it
  could not be read (`:enoent` when it is not there, `:unwritten` when
  nothing would ever write it).
  """
  @type t :: %__MODULE__{
          relation: String.t(),
          path: Path.t(),
          reason: File.posix() | :badarg | :terminated | :system_limit | :unwritten
        }

  @impl true
  def message(%__MODULE__{relation: relation, path: path, reason: :unwritten}) do
    "the #{relation} relation (#{path}) is an input nothing writes: it is not a relation " <>
      "of Argus.Schema, and no stage publishes it. It is not read as an empty relation: a " <>
      "program that reads it would find no rows and say nothing. Check the name, or " <>
      "output it from the stage that derives it"
  end

  def message(%__MODULE__{relation: relation, path: path, reason: reason}) do
    "the #{relation} relation's file could not be read (#{:file.format_error(reason)}): " <>
      "#{path}. Every writer of a facts or output directory leaves a file for each of its " <>
      "relations, empty when it has none, so an absent one is not read as no rows: the " <>
      "directory changed under its reader, or is not the one it was handed"
  end
end
