defmodule Herbrand.CheckDiagnosticsTest do
  @moduledoc """
  What a reader of a diagnostic sees: the rendered text of the faults a
  rule author is most likely to make, each against the rule modules it
  was made in.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Link

  @tables {"lib/rules/ets/tables.ex",
           ~S"""
           defmodule Herbrand.CheckDiagnosticsTest.Tables do
             use Herbrand.Rules

             @doc "A table and the process that made it."
             input ets_new(table: symbol, owner: symbol)

             @doc "A table's size in rows, as last measured."
             input ets_size(table: number, rows: number)

             input process_exit(owner: symbol, at: int64)
           end
           """}

  # What the case shows, its entry module, the rule modules it adds to
  # the tables above (each a file and its text), and the one error they
  # make, as rendered.
  @goldens [
    {"a type mismatch across two atoms", Lifetime,
     [
       {"lib/rules/ets/lifetime.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Lifetime do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation outlives(table: symbol, rows: number)
          output outlives

          rule outlives(tab, n) do
            ets_new(table: tab, owner: p)
            process_exit(owner: p)
            ets_size(table: tab, rows: n)
          end
        end
        """}
     ],
     ~S"""
     error[H0401]: field types disagree
        ╭─[lib/rules/ets/lifetime.ex:12:21]
        │
      8 │
      9 │   rule outlives(tab, n) do
     10 │     ets_new(table: tab, owner: p)
        •                    ─┬─
        •                     ╰── `tab` is a `symbol` here (`ets_new.table`)
     11 │     process_exit(owner: p)
     12 │     ets_size(table: tab, rows: n)
        •                     ─┬─
        •                      ╰── `tab` is a `number` here (`ets_size.table`)
     13 │   end
     14 │ end
        │
        ╰─────
          note: a variable has one type in a rule: a `symbol` is never a `number`
          help: use two variables, or convert one use (`to_string(n)`, `to_float(n)`)
     """},
    {"a misspelled field, with the nearest field as help", Owners,
     [
       {"lib/rules/ets/owners.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Owners do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation owned(owner: symbol)
          output owned

          rule owned(p) do
            ets_new(tabel: "config", owner: p)
            process_exit(owner: p)
          end
        end
        """}
     ],
     ~S"""
     error[H0102]: relation `ets_new` has no field `tabel`
        ╭─[lib/rules/ets/owners.ex:10:13]
        │
      8 │
      9 │   rule owned(p) do
     10 │     ets_new(tabel: "config", owner: p)
        •             ──┬───
        •               ╰── its fields are `table`, `owner`
     11 │     process_exit(owner: p)
     12 │   end
        │
        ╰─────
          help: did you mean `table`?
     """},
    {"a head variable that one alternative does not bind", Sizes,
     [
       {"lib/rules/ets/sizes.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Sizes do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation sized(table: symbol, rows: number)
          output sized

          rule sized(tab, n) do
            ets_new(table: tab, owner: p)
            ets_size(rows: n) or process_exit(owner: p)
          end
        end
        """}
     ],
     ~S"""
     error[H0601]: the head's variable `n` is bound by no literal of the body
        ╭─[lib/rules/ets/sizes.ex:9:19]
        │
      7 │   output sized
      8 │
      9 │   rule sized(tab, n) do
        •                   ┬
        •                   ╰── `n` has no value here
     10 │     ets_new(table: tab, owner: p)
     11 │     ets_size(rows: n) or process_exit(owner: p)
        •                          ─────┬──────
        •                               ╰── when this alternative holds, nothing binds `n`
     12 │   end
     13 │ end
        │
        ╰─────
          note: a positive atom binds its variables, and so does `n = value`
          help: bind the variable with a positive atom or an equality, or write a constant
     """},
    {"a negation cycle through two relations in two modules", Dropped,
     [
       {"lib/rules/ets/held.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Held do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation held(table: symbol)
          relation dropped(table: symbol)

          rule held(tab) do
            ets_new(table: tab)
            not dropped(tab)
          end
        end
        """},
       {"lib/rules/ets/dropped.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Dropped do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Held

          output held

          rule dropped(tab) do
            ets_new(table: tab, owner: p)
            process_exit(owner: p)
            held(tab)
          end
        end
        """}
     ],
     ~S"""
     error[H0701]: `dropped` is negated inside the recursion that derives it
        ╭─[lib/rules/ets/held.ex:11:9]
        │
      7 │   relation dropped(table: symbol)
      8 │
      9 │   rule held(tab) do
        •        ─┬──
        •         ╰── `held` is derived from `dropped` here
     10 │     ets_new(table: tab)
     11 │     not dropped(tab)
        •         ───┬───
        •            ╰── `dropped` is still being derived when `held` reads its absence
     12 │   end
     13 │ end
        │
        ├─[lib/rules/ets/dropped.ex:8:8]
        │
      6 │   output held
      7 │
      8 │   rule dropped(tab) do
        •        ───┬───
        •           ╰── `dropped` is derived from `held` here
      9 │     ets_new(table: tab, owner: p)
     10 │     process_exit(owner: p)
        │
        ╰─────
          note: the recursion: `held` → not `dropped` → `held`
          note: a negation reads a relation that is complete: negate in a rule after the recursion, or derive `dropped` without reading `held`
          help: derive the negated relation below the recursion, in rules that do not read what the recursion derives
     """},
    {"a lattice value tested in its own recursion by a test a better value fails", Depth,
     [
       {"lib/rules/ets/depth.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Depth do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation nested(table: symbol, depth: max(number))
          output nested

          rule nested(tab, 0), do: ets_new(table: tab)

          rule nested(tab, d + 1) do
            nested(owner, d)
            ets_new(table: tab, owner: owner)
            d < 5
          end
        end
        """}
     ],
     ~S"""
     error[H0703]: `d`, the greatest value of `nested`, is read inside the recursion that derives it in a way a greater value undoes
        ╭─[lib/rules/ets/depth.ex:12:19]
        │
     10 │
     11 │   rule nested(tab, d + 1) do
     12 │     nested(owner, d)
        •                   ┬
        •                   ╰── `d` is the greatest value so far
     13 │     ets_new(table: tab, owner: owner)
     14 │     d < 5
        •     ┬
        •     ╰── this comparison can turn false as `d` gets greater
     15 │   end
     16 │ end
        │
        ╰─────
          note: a later round may replace the value, and what was derived from the old one must still hold: a recursion that reads it otherwise may never settle, and FlowLog does not terminate on one
          help: inside its own recursion a greatest value may flow into a `max` column (`d`, `d + 1`), be tested by a comparison that stays true as it gets greater (`d > 5`, `d >= n`), or be left unread (`_`); read its exact value in a rule of a relation the recursion does not read
     """},
    {"an error in a component's rule, reached through an instance", Spread,
     [
       {"lib/rules/reach.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Reach do
          use Herbrand.Rules

          component Reach do
            relation seed(table: symbol)
            relation reaches(table: symbol, depth: min(number))

            rule reaches(tab, 0), do: seed(tab)

            rule reaches(tab, d <> "+") do
              reaches(tab, d)
              seed(tab)
            end
          end
        end
        """},
       {"lib/rules/ets/spread.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Spread do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables
          include Herbrand.CheckDiagnosticsTest.Reach

          instance spread = Reach

          relation far(table: symbol)
          output far

          rule spread.seed(tab), do: ets_new(table: tab)
          rule far(tab), do: spread.reaches(tab, 3)
        end
        """}
     ],
     ~S"""
     error[H0411]: `<>` is given a `number` and takes a `symbol`
        ╭─[lib/rules/reach.ex:10:23]
        │
      8 │     rule reaches(tab, 0), do: seed(tab)
      9 │
     10 │     rule reaches(tab, d <> "+") do
        •                       ┬
        •                       ╰── this is a `number`
     11 │       reaches(tab, d)
     12 │       seed(tab)
        │
        ├─[lib/rules/ets/spread.ex:7:3]
        │
      5 │   include Herbrand.CheckDiagnosticsTest.Reach
      6 │
      7 │   instance spread = Reach
        •   ───┬────
        •      ╰── in the instance made here
      8 │
      9 │   relation far(table: symbol)
        │
        ╰─────
          help: `to_string(n)` makes a string of a number
     """},
    {"an integer too wide for its column", Large,
     [
       {"lib/rules/ets/large.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Large do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation budget(table: symbol, rows: number)
          output budget

          rule budget(tab, 4_294_967_296) do
            ets_new(table: tab)
          end
        end
        """}
     ],
     ~S"""
     error[H0403]: 4294967296 does not fit a `number`
        ╭─[lib/rules/ets/large.ex:9:20]
        │
      7 │   output budget
      8 │
      9 │   rule budget(tab, 4_294_967_296) do
        •                    ──────┬──────
        •                          ╰── `budget.rows` is a `number`, which holds -2147483648 to 2147483647
     10 │     ets_new(table: tab)
     11 │   end
        │
        ╰─────
          help: an `int64` column holds it
     """},
    {"two nominal types meeting in one variable, with the relation that relates them", Swapped,
     [
       {"lib/rules/code/swapped.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Swapped do
          use Herbrand.Rules

          type func_id :: subtype(symbol)
          type instr_id :: subtype(symbol)

          input function(id: func_id, name: symbol)

          input instruction(id: instr_id, func: func_id, op: symbol)

          input call_site(site: instr_id, callee: func_id)

          relation named_callee(name: symbol)
          output named_callee

          rule named_callee(n) do
            call_site(site: f)
            function(id: f, name: n)
          end
        end
        """}
     ],
     ~S"""
     error[H0501]: two nominal types meet in `f`: `instr_id` and `func_id`
        ╭─[lib/rules/code/swapped.ex:18:18]
        │
     15 │
     16 │   rule named_callee(n) do
     17 │     call_site(site: f)
        •                     ┬
        •                     ╰── `f` is `instr_id` here (`call_site.site`)
     18 │     function(id: f, name: n)
        •                  ┬
        •                  ╰── `f` is `func_id` here (`function.id`)
     19 │   end
     20 │ end
        │
        ╰─────
          note: `instr_id` and `func_id` are both `symbol` values and are different types: a column of one never joins a column of the other
          help: `call_site` and `instruction` each have a column of `instr_id` and a column of `func_id`: join through the one that relates them as you mean; or, if the one value is meant as both, write `as(f, func_id)`
     """},
    {"a parent's value derived into a subtype's column", Narrowed,
     [
       {"lib/rules/code/narrowed.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Narrowed do
          use Herbrand.Rules

          type func_id :: subtype(symbol)

          input export(module: symbol, name: symbol)

          relation entry(func: func_id)
          output entry

          rule entry(n) do
            export(name: n)
          end
        end
        """}
     ],
     ~S"""
     error[H0503]: `symbol` is derived where `entry.func` holds `func_id`
        ╭─[lib/rules/code/narrowed.ex:11:14]
        │
      9 │   output entry
     10 │
     11 │   rule entry(n) do
        •              ┬
        •              ╰── this is `symbol`
     12 │     export(name: n)
     13 │   end
        │
        ╰─────
          note: every `func_id` is a `symbol`, and not every `symbol` is a `func_id`
          help: read `n` from a column that is `func_id`, or write `as(n, func_id)` if it is one
     """},
    {"a relation with a preference derived inside a recursion", Heirs,
     [
       {"lib/rules/ets/heirs.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Heirs do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation heir(table: symbol, owner: symbol), prefer: [by: [:table]]
          output heir

          rule heir(tab, p), tier: 1, do: ets_new(tab, p)

          rule heir(tab, p) do
            heir(other, p)
            ets_new(table: tab, owner: other)
          end
        end
        """}
     ],
     ~S"""
     error[H0805]: `heir` has a preference and is derived inside a recursion
        ╭─[lib/rules/ets/heirs.ex:11:8]
        │
      9 │   rule heir(tab, p), tier: 1, do: ets_new(tab, p)
     10 │
     11 │   rule heir(tab, p) do
        •        ─┬──
        •         ╰── this rule reads what is derived from `heir`
     12 │     heir(other, p)
     13 │     ets_new(table: tab, owner: other)
        │
        ╰─────
          note: which rows of `heir` stand is decided from tiers that are complete, and a recursion through `heir` is not complete until `heir` is
          note: a `min` or `max` column chooses among rows inside a recursion
          note: inside a recursion a preference stands only where what decides it lies below the recursion: each earlier rule's body is literals the later rule's body holds too and a condition that reads nothing the recursion derives
          note: of a rule of tier 1 and one of tier 0: the earlier rule reads `heir`, which is derived inside the recursion, where the later rule does not read it of the same values
          help: make each later tier's rule the earlier one's with literals left out, and what the earlier one adds read only relations below the recursion; or write the negation yourself
     """},
    {"a witness joined on inside the recursion that derives it", Oldest,
     [
       {"lib/rules/ets/oldest.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Oldest do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation oldest(owner: symbol, at: min(int64), table: witness(symbol))
          output oldest

          rule oldest(p, at, tab) do
            ets_new(tab, p)
            process_exit(p, at)
          end

          rule oldest(heir, at, tab) do
            oldest(p, at, tab)
            ets_new(table: p, owner: heir)
            ets_new(table: tab)
          end
        end
        """}
     ],
     ~S"""
     error[H0809]: a witness of `oldest` is read inside the recursion that derives it
        ╭─[lib/rules/ets/oldest.ex:15:5]
        │
     13 │
     14 │   rule oldest(heir, at, tab) do
     15 │     oldest(p, at, tab)
        •     ──┬───
        •       ╰── `tab` stands only here and as the same witness of `oldest`
     16 │     ets_new(table: p, owner: heir)
     17 │     ets_new(table: tab)
        │
        ╰─────
          note: inside its recursion a witness is not final. A rule there may carry it: every witness of the atom into the same witness of the head, and nowhere else, with the head's lattice value the atom's, or that plus or minus a constant
          note: a rule after the recursion reads a witness as any column
          help: carry each witness of the atom into the same witness of the head, or read it in a rule after the recursion
     """},
    {"a preference grouped by a misspelled column, with the nearest column as help", Sized,
     [
       {"lib/rules/ets/sized.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Sized do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation sized(table: symbol, rows: number), prefer: [by: [:tabel]]
          output sized

          rule sized(tab, 0), do: ets_new(table: tab)
        end
        """}
     ],
     ~S"""
     error[H0801]: `sized` is grouped by `tabel`, which is no column of it
       ╭─[lib/rules/ets/sized.ex:6:63]
       │
     4 │   include Herbrand.CheckDiagnosticsTest.Tables
     5 │
     6 │   relation sized(table: symbol, rows: number), prefer: [by: [:tabel]]
       •                                                               ──┬──
       •                                                                 ╰── here
     7 │   output sized
     8 │
       │
       ╰─────
         note: `by:` names the columns that say which rows of `sized` compete
         help: did you mean `table`?
     """},
    {"a later tier of a relation with no preference", Late,
     [
       {"lib/rules/ets/late.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Late do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation owned(owner: symbol)
          output owned

          rule owned(p), do: ets_new(owner: p)
          rule owned(p), tier: 1, do: process_exit(owner: p)
        end
        """}
     ],
     ~S"""
     error[H0804]: this rule is in tier 1, and `owned` has no preference
        ╭─[lib/rules/ets/late.ex:10:8]
        │
      8 │
      9 │   rule owned(p), do: ets_new(owner: p)
     10 │   rule owned(p), tier: 1, do: process_exit(owner: p)
        •        ──┬──
        •          ╰── here
     11 │ end
     12 │
        │
        ╰─────
          help: declare `relation owned(...), prefer: [by: [...]]`, or leave `tier:` out
     """},
    {"a relation named as lowering names a tier of another", Named,
     [
       {"lib/rules/ets/named.ex",
        ~S"""
        defmodule Herbrand.CheckDiagnosticsTest.Named do
          use Herbrand.Rules

          include Herbrand.CheckDiagnosticsTest.Tables

          relation owned(table: symbol, owner: symbol), prefer: [by: [:table]]
          output owned

          relation owned__any0(table: symbol)
          output owned__any0

          rule owned(tab, p), do: ets_new(tab, p)
          rule owned(tab, ""), tier: 1, do: ets_new(owner: tab)
          rule owned__any0(tab), do: ets_new(table: tab)
        end
        """}
     ],
     ~S"""
     error[H1115]: relation `owned__any0` has a name that lowering `owned` makes
        ╭─[lib/rules/ets/named.ex:9:12]
        │
      4 │   include Herbrand.CheckDiagnosticsTest.Tables
      5 │
      6 │   relation owned(table: symbol, owner: symbol), prefer: [by: [:table]]
        •            ──┬──
        •              ╰── `owned` is lowered to relations named for it
      7 │   output owned
      8 │
      9 │   relation owned__any0(table: symbol)
        •            ─────┬─────
        •                 ╰── here
     10 │   output owned__any0
     11 │
        │
        ╰─────
          note: a relation with a preference or a witness column is lowered to relations named `owned__...` for an engine that does not hold the feature
          help: name `owned__any0` otherwise
     """}
  ]

  setup_all do
    {file, source} = @tables
    Code.compile_string(source, file)
    :ok
  end

  # The errors of the program linked from `entry`, and the sources to
  # render them against.
  defp errors(entry, sources) do
    for {file, source} <- sources, do: Code.compile_string(source, file)

    diagnostics =
      case Link.trace(Module.concat(__MODULE__, entry)) do
        {:ok, linked} -> Check.diagnostics(linked)
        {:error, error} -> [Check.link_error(error)]
      end

    {Enum.filter(diagnostics, &Diagnostic.error?/1), Map.new([@tables | sources])}
  end

  # pentiment pads an empty source line; a file here does not keep the pad.
  defp unpadded(text) do
    text |> String.split("\n") |> Enum.map_join("\n", &String.trim_trailing/1)
  end

  describe "rendered" do
    for {title, entry, sources, expected} <- @goldens do
      test title do
        assert {[diagnostic], sources} = errors(unquote(entry), unquote(sources))
        rendered = Diagnostic.format(diagnostic, sources: sources)
        assert unpadded(rendered) <> "\n" == unquote(expected)
      end
    end
  end
end
