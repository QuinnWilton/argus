defmodule Argus.Test.Idioms do
  @moduledoc """
  Small programs over argus's own rule modules, solved on the reference
  engine with a handful of hand-written facts (`Argus.Rules.IdiomsTest`).

  Each program includes the library as an analysis does and names as its
  outputs the relations a test asks about, so a rule is held to what it
  says without a project that happens to fire it. `solve/2` takes rows by
  column name and fills the columns a test does not care about.
  """

  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Program
  alias Herbrand.Reference

  @typedoc "A row by column name; a column left out is empty (`\"\"` or 0)."
  @type row :: keyword()

  @doc """
  The rows of every output of the program linked from `module`, given
  `facts` for its inputs. An input the program reads that `facts` does
  not name is empty.
  """
  @spec solve(module(), %{optional(String.t()) => [row()]}) :: %{String.t() => [[term()]]}
  def solve(module, facts) when is_atom(module) and is_map(facts) do
    program = Link.link!(module)

    declared =
      for %IR.Relation{name: name, fields: fields} <- program.statements,
          into: %{},
          do: {name, fields}

    inputs =
      for %{name: name} <- Program.manifest!(program).inputs, into: %{} do
        fields = Map.fetch!(declared, name)
        {name, Enum.map(Map.get(facts, name, []), &positional(name, fields, &1))}
      end

    case Map.keys(facts) -- Map.keys(inputs) do
      [] -> :ok
      unread -> raise ArgumentError, "the program reads no #{Enum.join(unread, ", ")}"
    end

    {:ok, rows} = Reference.solve(Herbrand.TestCheck.check!(program), inputs)

    Map.new(rows, fn {name, rows} ->
      types = Enum.map(Map.fetch!(declared, name), & &1.type)
      {name, for(row <- rows, do: Enum.zip_with(types, row, &read/2))}
    end)
  end

  defp positional(relation, fields, row) do
    names = Enum.map(fields, &String.to_atom(&1.name))

    case Keyword.keys(row) -- names do
      [] ->
        Enum.map(fields, fn field ->
          value(field.type, Keyword.get(row, String.to_atom(field.name), blank(field.type)))
        end)

      unknown ->
        raise ArgumentError, "#{relation} has no column #{inspect(unknown)}"
    end
  end

  # A column of a type host code holds as text (a function's ID, a
  # module, what a process runs, an object: `Argus.Values.spelled/2`)
  # takes the text, as a test writes it, and hands the reference engine
  # the value; an answer's values of those types are read back as the
  # text. An object is read from text only as an extractor names one, so
  # a test that names its own hands the value (`{:started, "server",
  # "S"}`, `{:alloc, "payload"}`), which is read back as the text the
  # rules always spelled it (`"server S"`, `"payload"`).
  @spelled %{"func_id" => :func_id, "module" => :module, "runs" => :runs, "object" => :object}

  # The constructors of an object, each with its width as a tuple.
  @objects [
    alloc: 2,
    part: 3,
    started: 3,
    ets: 2,
    pair: 2,
    kept: 2,
    kept_result: 2,
    built: 3,
    outside: 2,
    child: 3
  ]

  defp value({:named, type}, text) when is_map_key(@spelled, type) and is_binary(text),
    do: text |> then(&Argus.Values.spelled(@spelled[type], &1)) |> inner()

  defp value(_type, value), do: value

  # A function inside a value is the value too.
  defp inner({:function, id}) when is_binary(id),
    do: {:function, Argus.Values.function(id)}

  defp inner(value), do: value

  # A module and what a process runs are read by the column's type:
  # their constructors' names are other unions' too (`{:dynamic}` is an
  # `ident` as well), and only the type says which text one is. Neither
  # is held inside another value, so the column is the one place to ask.
  defp read({:named, "module"}, value), do: Argus.Values.spelling(:module, value)
  defp read({:named, "runs"}, {:function, function}), do: id(function)
  defp read({:named, "runs"}, value), do: Argus.Values.spelling(:runs, value)
  defp read(_type, value), do: id(value)

  defp id({:mfa, _mod, _name, _arity} = function), do: Argus.Values.function_id(function)

  defp id(value) when is_tuple(value) do
    read = value |> Tuple.to_list() |> Enum.map(&id/1) |> List.to_tuple()

    if {elem(read, 0), tuple_size(read)} in @objects,
      do: Argus.Values.spelling(:object, read),
      else: read
  end

  defp id(value), do: value

  defp blank(type) when type in [:int32, :int64], do: 0
  defp blank({:named, "label"}), do: 0
  defp blank({:named, "func_id"}), do: {:mfa, "", "", 0}
  defp blank({:named, "module"}), do: {:dynamic}
  defp blank({:named, "runs"}), do: {:dynamic}
  defp blank({:named, "object"}), do: {:alloc, ""}
  defp blank(_type), do: ""
end

defmodule Argus.Test.Idioms.Callbacks do
  @moduledoc """
  `callback_function` and `state_setter`, answered over hand-written
  facts.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp

  output callback_function
  output state_setter
end

defmodule Argus.Test.Idioms.Targets do
  @moduledoc "The call and cast relations that read a spelled target as a module."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp

  output sync_dependency
  output sync_site
  output async_dependency
  output sync_request_at
  output async_request_at
  output sync_dependency_timeout
end

defmodule Argus.Test.Idioms.Uses do
  @moduledoc "What an analysis that asks about signals reads of the points-to stage's rows."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.Signals

  output pid_target
  output pid_use
  output call_target
  output signal_target
end

defmodule Argus.Test.Idioms.Calls do
  @moduledoc "The same for an analysis that does not include signals.dl."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp

  output pid_target
  output pid_use
  output call_target
end

defmodule Argus.Test.Idioms.Clauses do
  @moduledoc """
  The clause a site is in, where the site is found by a recursion:
  `site_clause` over the sites a demanded function waits at, and
  `clause_of` over the calls that lead to a `:global` operation.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.GlobalReach

  rule site_request_asked(f), do: function_def(func: f, name: "asks")

  output site_clause
  output clause_of
end

defmodule Argus.Test.Idioms.Caught do
  @moduledoc "The classes a `catch` expression and a total handler cover."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Exceptions

  output covered_by_catch
end

defmodule Argus.Test.Idioms.Concurrent do
  @moduledoc """
  One instance of `RunsConcurrently`, seeded with the functions named
  `helper`: the entries that reach a seed, and the requests a server
  may be asked.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.RequestEntry
  include Argus.Rules.Clientlib.Concurrency

  instance runs = RunsConcurrently
  rule runs.seed(f), do: function_def(func: f, name: "helper")

  relation entry_reaches(entry: module_name, func: func_id)
  rule entry_reaches(e, f), do: runs.entry_reaches({:entry_module, e}, f)
  output entry_reaches

  relation requested(mod: module, kind: symbol, tag: clause_tag)
  rule requested(m, k, t), do: runs.requested(m, k, t)
  output requested
end
