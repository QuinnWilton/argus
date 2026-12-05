# Reading argus's facts and findings

For code that reads what argus computes without writing rules: an editor
integration, a report of its own, a tool that shows facts beside source.
Rule authors start at [writing rules inside argus](rule-author.md), and a
package's author at [writing a package's rules](package-author.md).

Every example here runs (`test/docs/guides_test.exs`). They read this module,
compiled as any module of a project is:

```elixir
defmodule Lobby.Board do
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    table = :ets.new(:board, [:named_table, :public])
    :ets.insert(table, {:opened, :erlang.system_time(:second)})
    {:ok, table}
  end

  def stamp(event), do: {event, :erlang.system_time(:second)}
end
```

## Three things to read

| You want | Call | You get |
|---|---|---|
| What is wrong with the program | `Argus.run_analyses/2` | Findings: severity, prose, a kind, and where. |
| The rows one analysis or one rule module derives | `Argus.analyze/3` | Rows by output relation, values decoded. |
| What argus read off the bytecode | `Argus.facts/3` for one relation, `Argus.Pipeline.extract/2` for all of them | Facts. |

## Findings

`Argus.run_analyses/2` answers an `Argus.Findings` struct: the `findings`,
the analyses that `ran`, those that `degraded` (an analysis that could not
finish reports nothing, and says so here), and `notices`.

```elixir
iex> {:ok, result} = Argus.run_analyses([Lobby.Board], analyses: [:ets])
iex> result.degraded
[]
iex> for finding <- result.findings, do: {finding.kind, finding.mfa}
[{"ets_unprotected_owner", {Lobby.Board, :init, 1}}]
```

A finding's `kind` is its output relation, and what its analysis reads off
the row to tell cases apart (`"unhandled_info/late"`). It is the stable name
of what was found: match on it, and treat `title` and `detail` as prose that
may be reworded. `file`, `line` and `end_line` place the finding in its
source; `related` holds the other frames of the same defect.

## Facts, in this process

`Argus.Pipeline.extract/2` answers the facts of some modules as a map: each
relation's facts as lists of text, the shape a fact file has.

```elixir
iex> {:ok, raw} = Argus.Pipeline.extract([Lobby.Board])
iex> [_site, caller, mod, func | _rest] = Enum.find(raw.remote_call, &("system_time" in &1))
iex> {mod, func}
{":erlang", "system_time"}
iex> caller =~ ~r/^\d+$/
true
```

The calling function is no text there, and that decides how the map is
read.

**A column that holds a value holds its id.** A function and every other
union value (`Argus.Values`) is written to a fact as an id:
a 128-bit number, in decimal, made from the value's hash. The value itself
is one fact of a *given relation* of its type (`func_id__mfa__given` for a
function), beside the facts that name it. An id means nothing apart from
those: it is not stable text to show, and two ids are compared only for
equality.

**So a part of the facts is taken with `Argus.Facts.project/3`**, never with
`Map.take/2`: it keeps the given relations the part's values are read from.
`Argus.Facts.decode/2` then reads each fact as a map by field name, with
every id replaced by its value: a function is its ID (`"Mod:name/arity"`), a
number an integer, an instruction an `Argus.InstrId`.

```elixir
iex> {:ok, raw} = Argus.Pipeline.extract([Lobby.Board])
iex> part = Argus.Facts.project(raw, [:remote_call])
iex> :func_id__mfa__given in Map.keys(part)
true
iex> typed = Argus.Facts.decode(part)
iex> Enum.sort(for call <- typed.remote_call, call.mod == ":ets", do: {call.caller, call.func, call.arity})
[{"Lobby.Board:init/1", "insert", 2}, {"Lobby.Board:init/1", "new", 2}]
```

The two orders agree: a part of the decoded facts is the decoded part.

```elixir
iex> {:ok, raw} = Argus.Pipeline.extract([Lobby.Board])
iex> relations = [:remote_call, :function_def]
iex> raw |> Argus.Facts.project(relations) |> Argus.Facts.decode() ==
...>   raw |> Argus.Facts.decode() |> Argus.Facts.project(relations)
true
```

A raw map cut down with `Map.take/2` decodes while none of its facts holds
an id, and is refused by name when one does:

```elixir
iex> {:ok, raw} = Argus.Pipeline.extract([Lobby.Board])
iex> error = catch_error(raw |> Map.take([:remote_call]) |> Argus.Facts.decode())
iex> error.message =~ "Argus.Facts.project"
true
```

`extract/2` with `format: :typed` answers the decoded map at once.

## Facts, through the graph

`Argus.facts/3` answers one fact relation of some modules through the query
graph (`Argus.Graph`), each fact a list of its columns, spelled as every row
argus hands out is (`Argus.Analysis`, "What a row holds"): text is the text, a
number an integer, a function its ID, any other union value a tuple, and no
column holds an id.

```elixir
iex> {:ok, facts} = Argus.facts([Lobby.Board], :function_def, store: Roux.Blob.temporary())
iex> "Lobby.Board:stamp/1" in for([func | _rest] <- facts, do: func)
true
iex> Enum.all?(facts, fn [_func, _mod, _name, arity | _rest] -> is_integer(arity) end)
true
```

A fact is its columns in the order the schema declares them
(`Argus.Schema.columns/1`). What the graph reads it keeps in its store, so a
module that has not changed since the call before is not extracted again:
`store:` names a store of the caller's own (a `Roux.Blob`, or the root of
one; a temporary store lasts one call), and the default is the store every
run shares. A name that is no fact relation raises, and so does a relation a
stage derives (`call_edge`): those rows are a program's to read
(`Argus.analyze/3`).

A frontend that already holds a database of the graph (a session it keeps
open, as an editor integration does) reads the same rows from it:

- `Argus.Graph.Relations.rows/3` is what `Argus.facts/3` answers, for a
  program of that database.
- `Argus.Graph.Relations.raw_rows/3` answers the facts as the fact file holds
  them, ids and all. It is for code that hands the facts on unread (to a
  facts directory, to another program's inputs) and for tests of the ids.

## Labels

Every label argus writes is numbered inside its function, from 1, in the
order the function defines them: the `label` columns of `label_at`, `jump`,
`branch`, `select_branch` and `function_entry`, and the blocks of
`Argus.Cfg`. A function's facts are then the same wherever it stands in its
module, so an edit to one function moves no fact of another. The compiler
numbers labels through the whole module, so a reader that shows the BEAM
file's own disassembly beside the facts reads each label back with
`Argus.Transcript.Function.file_label/2`:

```elixir
iex> function =
...>   Argus.Transcript.Function.canonical(
...>     Lobby.Board,
...>     {:function, :stamp, 1, 12, [{:label, 11}, {:label, 12}, {:jump, {:f, 11}}]},
...>     %{},
...>     %{}
...>   )
iex> function.instructions
[{:label, 1}, {:label, 2}, {:jump, {:f, 1}}]
iex> Argus.Transcript.Function.file_label(function, 2)
12
```

## Helpers read at their callers

A module has two readings, and which facts you hold depends on where you
read them.

`Argus.Pipeline.extract/2` reads a module as its BEAM file holds it: every
function of the file has its facts, and an instruction's index is its place
in the file's function. A reader that shows bytecode, or joins facts to a
disassembly of its own, reads these.

The analyses read a private function that only forwards (`defp
ask(server, request), do: GenServer.call(server, request, 5_000)`) or only
answers (`defp options, do: [verify: :verify_none]`) as its callers' own
code (`Argus.Pipeline.Forwarders`), and that is what the query graph
extracts: `Argus.facts/3`, `Argus.Graph.Relations.rows/3`, a debug bundle,
and `Argus.Pipeline.extract/2` with `inline_helpers: true`. A call into the
graph that says `inline_helpers: false` reads the modules as compiled. There
such a helper has no `function_def`, and each caller holds the helper's
instructions where its call stood. Nothing of that is silent. The relation
`inlined` has a row for each instruction that is a helper's and not its
function's own: the helper, the instruction's index there, and `at`, the
index the caller's call has in the file. So the functions the file holds
and the analyses do not are the `helper` column, and a caller's index in
the file is its index here, less the helper's instructions before it, plus
one for each call they stand for.

A finding at a helper's instruction points at the caller, at the line the
call is written on. Several callers reported alike for one instruction of a
helper are one finding, whose `related` frames name the other callers.

## A facts directory

`Argus.Pipeline.run/3` and `mix argus.flowlog facts` write the facts as
files, one `<relation>.facts` each, tab-separated. `mix argus.flowlog facts`
writes the modules as the analyses read them, and `Argus.Pipeline.run/3`
does with `inline_helpers: true`: a directory a program is to be solved
over holds that reading. A directory says how its
ids were computed in a file beside them, `facts.format`
(`Argus.Facts.Format`), and a program that reads a value from its inputs is
solved only over a directory of this version's format: one written by an
older argus is extracted again, not read. `mix argus.facts diff A B`
compares two directories relation by relation, values by what they spell and
not by their ids.
