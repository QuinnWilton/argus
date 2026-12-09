defmodule Argus.Facts.Format do
  @moduledoc """
  The format a facts directory says it is written in.

  A fact file holds a union value (a function, a list) as its id
  (`Argus.Values`, "Ids and given rows"), and a program computes the id
  of each value it builds the same way. A directory written when an id
  was computed otherwise holds numbers that are no id any program at
  this version computes: every join of a value the facts hold with one a
  rule builds is empty, and the solve answers fewer rows and no error.
  So a directory says how it was written, in a file beside its
  relations (`file/0`), and a program that reads a value from its
  inputs is solved over one that says this version's format and no
  other (`check/1`, `Argus.FlowLog.Values.reads?/1`).

  Whatever writes a facts directory marks it (`mark/1`):
  `Argus.Pipeline.run/3`, `Argus.Pipeline.write_facts/2` and the
  directories `Argus.Run` fills from the graph. A directory made by
  hand, with ids from `Argus.Values.encode/2`, is marked by its maker.
  """

  # The format moves with every change to how a directory's values are
  # spelled. Most come from `Argus.Schema.Types`: an id is computed from
  # its type's and constructor's names, so a constructor that is added,
  # renamed or given other fields there is a new format here, in the same
  # commit.
  #
  # 2: an id is the first 128 bits of the value's hash. A directory with
  # no marker was written before there was one, when an id was 64 bits.
  # 3: an id is computed from the names of its value's type and
  # constructor, and constructors were renamed (`runs`'s `function`,
  # `module`'s `dynamic` and those renamed with them): a directory of
  # format 2 holds the old names' ids.
  # 4: a parameter's position and an arity are numbers in every column,
  # the `source` constructor `param`'s field among them: a directory of
  # format 3 holds them as text, and the ids of `param` over text.
  # 5: a column that names the function a call calls holds the function
  # (`spawn_call`'s `api` and the like): a directory of format 4 holds
  # its text there, which is no function's id.
  # 6: a column that held a number or a word standing for something its
  # values are not holds a union's value (`timer_arm`'s `message`, with
  # the parameter and the literal that sat beside it): a directory of
  # format 5 holds the words, and the columns that are gone.
  # 7: a message is a union's value (`process_send_var`'s `message`,
  # `receive_shape`'s `shape`), and so is a clause's tuple size
  # (`callback_open`'s and `callback_tag_shape`'s `arity`): a directory
  # of format 6 holds the text a finding showed and a number or -1.
  # 8: a function's kind and the function a closure is written in are
  # facts (`function_kind`, `closure_of`), which the rules read where
  # they tested a name's text: a directory of format 7 has neither, and
  # every rule that asks a kind would find none.
  # 9: a word or a number that stood for "none" or "any" in a fact's
  # column is a constructor of a union (a clause's tag in
  # `continue_return`, `timeout_return`, `statem_insert`, `returned_update`
  # and `state_return`, and the columns converted with it): a directory
  # of format 8 holds the words.
  # 10: a handler clause that tests no class has a row under each class
  # it takes in `catch_tag`, `catch_tuple_tag` and `catch_inner_tag`: a
  # directory of format 9 holds one row under `*` there, which is no
  # class a rule can ask those relations for.
  # 11: the condition a code call site needs is a union's value
  # (`code_site_gate`'s `gate`): a directory of format 10 holds a
  # parameter and a literal there, `-1` and `""` where none is proved.
  # 12: the head of a gen_statem clause that tests nothing is a fact
  # (`untested_clause`), which the rule that reports such a clause reads
  # to name it: a directory of format 11 has none, and every such clause
  # would be reported without its head.
  # 13: an argument that is a value its caller made is a fact
  # (`arg_made`), which the arguments stage publishes for the rule that
  # translates a callee's key into its caller's terms: a directory of
  # format 12 has none, and no pair meets across such a call.
  # 14: the calls a function makes only once an admission control lets it
  # are facts (`admitted_start`, `admitted_call`), which the rule that
  # reports a request's children reads: a directory of format 13 has
  # none, and every start would be reported as one no control admits.
  @format 14

  @file_name "facts.format"

  @typedoc "What a directory says of its format: the number, none, or text that is no number."
  @type found :: pos_integer() | :none | :unreadable

  @doc "The format this version writes and reads."
  @spec format() :: pos_integer()
  def format, do: @format

  @doc "The name of the file in a facts directory that holds its format."
  @spec file() :: String.t()
  def file, do: @file_name

  @doc "Marks `dir` as written in this version's format."
  @spec mark(Path.t()) :: :ok | {:error, {:write_failed, Path.t(), File.posix()}}
  def mark(dir) do
    path = Path.join(dir, @file_name)

    case File.write(path, "#{@format}\n") do
      :ok -> :ok
      {:error, reason} -> {:error, {:write_failed, path, reason}}
    end
  end

  @doc """
  Whether `dir` says this version's format: `:ok`, or `{:error,
  {:facts_format, dir, found}}` with what it says instead
  (`t:found/0`).
  """
  @spec check(Path.t()) :: :ok | {:error, {:facts_format, Path.t(), found()}}
  def check(dir) do
    case read(dir) do
      @format -> :ok
      found -> {:error, {:facts_format, dir, found}}
    end
  end

  @doc "What `dir` says of its format."
  @spec read(Path.t()) :: found()
  def read(dir) do
    with {:ok, content} <- File.read(Path.join(dir, @file_name)),
         {format, ""} when format > 0 <- Integer.parse(String.trim(content)) do
      format
    else
      {:error, :enoent} -> :none
      _other -> :unreadable
    end
  end

  @doc "A refusal of `check/1` as a sentence that says what to do."
  @spec describe({:facts_format, Path.t(), found()}) :: String.t()
  def describe({:facts_format, dir, found}) do
    says =
      case found do
        :none -> "does not say which format its facts are written in"
        :unreadable -> "holds a `#{@file_name}` that names no format"
        format -> "says its facts are written in format #{format}"
      end

    "the facts directory #{dir} #{says}, and this version of argus reads format " <>
      "#{@format}, in which a value's id is 128 bits computed from its type's and its " <>
      "constructor's names as this version declares them: the ids in its files are not the ids " <>
      "the program computes, so no row that holds a value would join. Extract the facts " <>
      "again (`mix argus.flowlog facts`, `Argus.Pipeline.run/3`); a directory written by " <>
      "hand in this format says so with `Argus.Facts.Format.mark/1`"
  end
end
