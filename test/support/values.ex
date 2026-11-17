defmodule Argus.Test.Values do
  @moduledoc """
  A producer that hands union values, and programs that read them: what
  the tests of values in fact files and through the stage graph run
  (`Argus.ValuesTest`, `Argus.Pipeline.ValuesTest`,
  `Argus.Graph.ValueStagesTest`).

  argus ships one type and one stage that hands a value on, so the
  tests bring what the machinery has beyond that as their own (nested
  types, a stage that reads another's values, a width of one bit): an
  extractor (`Extractor`) with relations and types of its own, two
  stages (`StageA`, then `StageB`, which reads what `StageA` publishes)
  and a program that reads both (`Reader`).
  """

  alias Argus.Extractor.CallSites
  alias Argus.InstrId

  defmodule Extractor do
    @moduledoc """
    Each remote call of a module as a value: `value_call(caller,
    aimed(site, callee))`, and `value_idle(func, idle())` for a function
    that makes none.
    """

    @behaviour Argus.Extractor

    @impl true
    def relations, do: [:value_call, :value_idle]

    @impl true
    def declarations do
      %{
        types: [
          %{
            name: :callee,
            doc: "What a call names: a function by its parts, or one of :erlang's by name.",
            constructors: [
              %{name: :known, fields: [mod: :symbol, name: :symbol, arity: :number]},
              %{name: :erlang, fields: [name: :symbol]}
            ]
          },
          %{
            name: :target,
            doc: "Where a function calls out, or nowhere.",
            constructors: [
              %{name: :aimed, fields: [site: :instr_id, callee: {:value, :callee}]},
              %{name: :idle, fields: []}
            ]
          }
        ],
        relations: [
          %{name: :value_call, fields: [caller: :func_id, target: {:value, :target}]},
          %{name: :value_idle, fields: [func: :func_id, target: {:value, :target}]}
        ]
      }
    end

    @impl true
    def extract(%{module: module, functions: functions}) do
      remote = for %{remote?: true} = site <- CallSites.index(module, functions), do: site
      calling = MapSet.new(remote, & &1.func_id)

      %{
        value_call:
          for %{func_id: func, idx: idx, mfa: {m, f, a}} <- remote do
            [func, {:aimed, InstrId.mint(func, idx), Argus.Test.Values.callee(inspect(m), f, a)}]
          end,
        value_idle:
          for {:function, name, arity, _entry, _instrs} <- functions,
              func = InstrId.func_id(module, name, arity),
              not MapSet.member?(calling, func) do
            [func, {:idle}]
          end
      }
    end
  end

  @doc "A callee as the extractor hands it, from a call's parts as the facts spell them."
  @spec callee(String.t(), atom() | String.t(), non_neg_integer()) :: tuple()
  def callee(":erlang", name, _arity), do: {:erlang, InstrId.name(name)}
  def callee(mod, name, arity), do: {:known, mod, InstrId.name(name), arity}

  defmodule Types do
    @moduledoc "The extractor's types and one a stage builds, as the rules declare them."
    use Herbrand.Rules

    include Argus.Rules.Types

    type callee :: known(mod: symbol, name: symbol, arity: number) | erlang(name: symbol)
    type target :: aimed(site: instr_id, callee: callee) | idle()
    type hop :: direct(callee: callee) | from(func: func_id, callee: callee)
  end

  defmodule Facts do
    @moduledoc "The extractor's relations, as a program reads them."
    use Herbrand.Rules

    include Argus.Test.Values.Types

    relation value_call(caller: func_id, target: target), mode: :mutable
    input value_call
    relation value_idle(func: func_id, target: target), mode: :mutable
    input value_idle
  end

  defmodule Direct do
    @moduledoc "Reads the facts' values alone: by pattern, and whole."
    use Herbrand.Rules

    include Argus.Test.Values.Facts

    relation callee_of(caller: func_id, callee: callee)
    output callee_of
    relation idle(func: func_id)
    output idle
    relation whole(caller: func_id, target: target)
    output whole
    relation wrapped(caller: func_id, hop: hop)
    output wrapped

    rule callee_of(f, c), do: value_call(f, {:aimed, _, c})
    rule idle(f), do: value_idle(f, {:idle})
    rule whole(f, t), do: value_call(f, t)
    rule wrapped(f, {:direct, c}), do: callee_of(f, c)
  end

  defmodule StageA do
    @moduledoc """
    Reads the facts' values by pattern and publishes relations that hold
    values: one the facts gave (`callee`) and one built here (`hop`).
    """
    use Herbrand.Rules

    include Argus.Test.Values.Facts

    relation called(caller: func_id, site: instr_id, callee: callee)
    output called, file: "called.facts"
    relation reach(caller: func_id, hop: hop)
    output reach, file: "reach.facts"

    rule called(f, s, c), do: value_call(f, {:aimed, s, c})
    rule reach(f, {:direct, c}), do: called(f, _, c)

    rule reach(f, {:from, f, c}) do
      called(f, _, c)
      c = {:erlang, _}
    end
  end

  defmodule FromA do
    @moduledoc "What `StageA` publishes, as a later program reads it."
    use Herbrand.Rules

    include Argus.Test.Values.Types

    relation called(caller: func_id, site: instr_id, callee: callee), mode: :mutable
    input called
    relation reach(caller: func_id, hop: hop), mode: :mutable
    input reach
  end

  defmodule StageB do
    @moduledoc """
    Reads values `StageA` derived, by pattern, beside values the facts
    give, and publishes both kinds on: a value the facts gave, one
    `StageA` built, and one built here that equals a value of the
    facts'.
    """
    use Herbrand.Rules

    include Argus.Test.Values.Facts
    include Argus.Test.Values.FromA

    relation erlang_reach(caller: func_id, name: symbol, hop: hop)
    output erlang_reach, file: "erlang_reach.facts"
    relation idle_target(func: func_id, target: target)
    output idle_target, file: "idle_target.facts"

    rule erlang_reach(f, n, h) do
      reach(f, h)
      h = {:direct, {:erlang, n}}
    end

    rule idle_target(f, t), do: value_idle(f, t)
    rule idle_target(f, {:aimed, s, c}), do: called(f, s, c)
  end

  defmodule FromB do
    @moduledoc "What `StageB` publishes, as a later program reads it."
    use Herbrand.Rules

    include Argus.Test.Values.Types

    relation erlang_reach(caller: func_id, name: symbol, hop: hop), mode: :mutable
    input erlang_reach
    relation idle_target(func: func_id, target: target), mode: :mutable
    input idle_target
  end

  defmodule Reader do
    @moduledoc """
    Reads the facts and both stages: a value by pattern through two
    stages, and one stage's value joined with the facts' by its id.
    """
    use Herbrand.Rules

    include Argus.Test.Values.Facts
    include Argus.Test.Values.FromA
    include Argus.Test.Values.FromB

    relation summary(caller: func_id, hop: hop, target: target)
    output summary
    relation idle(func: func_id)
    output idle
    relation rebuilt(func: func_id, target: target)
    output rebuilt
    relation from_erlang(func: func_id, name: symbol)
    output from_erlang

    rule summary(f, h, t) do
      erlang_reach(f, _, h)
      value_call(f, t)
    end

    rule idle(f), do: idle_target(f, {:idle})

    rule rebuilt(f, t) do
      idle_target(f, t)
      value_call(f, t)
    end

    rule from_erlang(f, n), do: reach(f, {:from, _, {:erlang, n}})
  end

  defmodule Joined do
    @moduledoc """
    Joins the facts' relations on a value and takes none apart: lowered
    to take its given values as checked, it reads no constructor's rows,
    and two values under one id would be one value to it.
    """
    use Herbrand.Rules

    include Argus.Test.Values.Facts

    relation same_target(caller: func_id, other: func_id)
    output same_target

    rule same_target(f, g) do
      value_call(f, t)
      value_call(g, t)
      f != g
    end
  end

  defmodule Passed do
    @moduledoc """
    A stage that hands a value on whole: it publishes `StageA`'s `hop`s
    under another name, builds none and takes none apart.
    """
    use Herbrand.Rules

    include Argus.Test.Values.FromA

    relation kept(caller: func_id, hop: hop)
    output kept, file: "kept.facts"

    rule kept(f, h), do: reach(f, h)
  end

  defmodule FromPassed do
    @moduledoc "What `Passed` publishes, as a later program reads it."
    use Herbrand.Rules

    include Argus.Test.Values.Types

    relation kept(caller: func_id, hop: hop), mode: :mutable
    input kept
  end

  defmodule PassedReader do
    @moduledoc """
    Reads `Passed` alone and takes its values apart: values `StageA`
    built, which only `StageA` holds the rows of.
    """
    use Herbrand.Rules

    include Argus.Test.Values.FromPassed

    relation via(caller: func_id, callee: callee)
    output via

    rule via(f, c), do: kept(f, {:direct, c})
  end

  # Programs that hold values of a type with a `limit:` and build none:
  # the world's types declared again, one of them limited, with the
  # relation the program reads and one rule that only carries.

  defmodule FewCallees do
    @moduledoc "Joins the facts' calls on their target, and is given more callees than its `callee` may hold."
    use Herbrand.Rules

    include Argus.Rules.Types

    type callee :: known(mod: symbol, name: symbol, arity: number) | erlang(name: symbol),
      limit: 1

    type target :: aimed(site: instr_id, callee: callee) | idle()

    relation value_call(caller: func_id, target: target), mode: :mutable
    input value_call
    relation same_target(caller: func_id, other: func_id)
    output same_target

    rule same_target(f, g) do
      value_call(f, t)
      value_call(g, t)
      f != g
    end
  end

  defmodule ManyCallees do
    @moduledoc "Joins the facts' calls on their target, and is given fewer callees than its `callee` may hold."
    use Herbrand.Rules

    include Argus.Rules.Types

    type callee :: known(mod: symbol, name: symbol, arity: number) | erlang(name: symbol),
      limit: 1_000_000

    type target :: aimed(site: instr_id, callee: callee) | idle()

    relation value_call(caller: func_id, target: target), mode: :mutable
    input value_call
    relation same_target(caller: func_id, other: func_id)
    output same_target

    rule same_target(f, g) do
      value_call(f, t)
      value_call(g, t)
      f != g
    end
  end

  defmodule FewHops do
    @moduledoc "Joins what `StageA` publishes on a value it built, and is given more hops than its `hop` may hold."
    use Herbrand.Rules

    include Argus.Rules.Types

    type callee :: known(mod: symbol, name: symbol, arity: number) | erlang(name: symbol)

    type hop :: direct(callee: callee) | from(func: func_id, callee: callee),
      limit: 1

    relation reach(caller: func_id, hop: hop), mode: :mutable
    input reach
    relation same_hop(caller: func_id, other: func_id)
    output same_hop

    rule same_hop(f, g) do
      reach(f, h)
      reach(g, h)
      f != g
    end
  end

  defmodule ManyHops do
    @moduledoc "Joins what `StageA` publishes on a value it built, and is given fewer hops than its `hop` may hold."
    use Herbrand.Rules

    include Argus.Rules.Types

    type callee :: known(mod: symbol, name: symbol, arity: number) | erlang(name: symbol)

    type hop :: direct(callee: callee) | from(func: func_id, callee: callee),
      limit: 1_000_000

    relation reach(caller: func_id, hop: hop), mode: :mutable
    input reach
    relation same_hop(caller: func_id, other: func_id)
    output same_hop

    rule same_hop(f, g) do
      reach(f, h)
      reach(g, h)
      f != g
    end
  end

  defmodule Mint do
    @moduledoc "A type two stages each build a value of, and what they publish."
    use Herbrand.Rules

    include Argus.Rules.Base

    type mint :: coin(name: symbol)
  end

  defmodule MintA do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Test.Values.Mint

    relation minted_a(coin: mint)
    output minted_a, file: "minted_a.facts"

    rule minted_a({:coin, "a"}), do: block_flow(from: _)
  end

  defmodule MintB do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Test.Values.Mint

    relation minted_b(coin: mint)
    output minted_b, file: "minted_b.facts"

    rule minted_b({:coin, "b"}), do: block_flow(from: _)
  end

  defmodule MintReader do
    @moduledoc """
    Joins what the two stages publish on the value: no row as the
    program is written, since the two coins differ.
    """
    use Herbrand.Rules

    include Argus.Test.Values.Mint

    relation minted_a(coin: mint), mode: :mutable
    input minted_a
    relation minted_b(coin: mint), mode: :mutable
    input minted_b

    relation shared(found: symbol)
    output shared

    rule shared("one coin") do
      minted_a(c)
      minted_b(c)
    end
  end

  defmodule TextExtractor do
    @moduledoc """
    `Extractor`'s facts as a producer wrote them before the column was a
    value's: the same relations, the value laid out in columns of text
    (`Argus.Test.Values.renaming/0` says how).
    """

    @behaviour Argus.Extractor

    @impl true
    def relations, do: [:value_call, :value_idle]

    @impl true
    def extract(data) do
      for {relation, rows} <- Extractor.extract(data), into: %{} do
        {relation, for([func, target] <- rows, do: [func | Argus.Test.Values.target(target)])}
      end
    end
  end

  defmodule TextDirect do
    @moduledoc "`Direct` over `TextExtractor`'s facts: the same rules, the values as text."
    use Herbrand.Rules

    include Argus.Rules.Types

    relation value_call(
               caller: symbol,
               kind: symbol,
               site: symbol,
               callee: symbol,
               mod: symbol,
               name: symbol,
               arity: symbol
             ),
             mode: :mutable

    input value_call

    relation value_idle(
               func: symbol,
               kind: symbol,
               site: symbol,
               callee: symbol,
               mod: symbol,
               name: symbol,
               arity: symbol
             ),
             mode: :mutable

    input value_idle

    relation callee_of(caller: symbol, callee: symbol, mod: symbol, name: symbol, arity: symbol)
    output callee_of
    relation idle(func: symbol)
    output idle

    relation whole(
               caller: symbol,
               kind: symbol,
               site: symbol,
               callee: symbol,
               mod: symbol,
               name: symbol,
               arity: symbol
             )

    output whole

    relation wrapped(
               caller: symbol,
               hop: symbol,
               callee: symbol,
               mod: symbol,
               name: symbol,
               arity: symbol
             )

    output wrapped

    rule callee_of(caller: f, callee: c, mod: m, name: n, arity: a) do
      value_call(caller: f, kind: "at", callee: c, mod: m, name: n, arity: a)
    end

    rule idle(f), do: value_idle(func: f, kind: "nowhere")

    rule whole(caller: f, kind: k, site: s, callee: c, mod: m, name: n, arity: a) do
      value_call(caller: f, kind: k, site: s, callee: c, mod: m, name: n, arity: a)
    end

    rule wrapped(caller: f, hop: "direct", callee: c, mod: m, name: n, arity: a) do
      callee_of(caller: f, callee: c, mod: m, name: n, arity: a)
    end
  end

  @doc """
  How the values were spelled as text before they were values
  (`Argus.Values.Renaming`): what `TextExtractor` writes and
  `TextDirect` answers.
  """
  @spec renaming() :: Argus.Values.Renaming.t()
  def renaming do
    %{
      "target" => &target/1,
      "callee" => &callee/1,
      "hop" => fn {:direct, callee} -> ["direct" | callee(callee)] end
    }
  end

  @doc "A target as columns of text."
  @spec target(tuple()) :: [String.t()]
  def target({:aimed, site, callee}), do: ["at", site | callee(callee)]
  def target({:idle}), do: ["nowhere", "", "", "", "", ""]

  @doc "A callee as columns of text."
  @spec callee(tuple()) :: [String.t()]
  def callee({:known, mod, name, arity}), do: ["known", mod, name, Integer.to_string(arity)]
  def callee({:erlang, name}), do: ["erlang", ":erlang", name, ""]

  @doc "The fixture modules the value tests extract."
  @spec modules() :: [module()]
  def modules, do: [Argus.Test.Fixtures.PidFlow.Hub, Argus.Test.Fixtures.PidFlow.Listener]

  @doc """
  The extractor's rows as it hands them, worked out from the pipeline's
  own `remote_call` and `function_def` rows: what a decoded fact file
  and the reference engine's inputs are held to.
  """
  @spec expected(%{atom() => [[String.t()]]}) :: %{String.t() => [list()]}
  def expected(facts) do
    calls =
      for [id, caller, mod, func, arity] <- Map.get(facts, :remote_call, []), uniq: true do
        [caller, {:aimed, id, callee(mod, func, String.to_integer(arity))}]
      end

    calling = MapSet.new(calls, &hd/1)

    idle =
      for [func | _] <- Map.get(facts, :function_def, []),
          not MapSet.member?(calling, func),
          uniq: true,
          do: [func, {:idle}]

    %{"value_call" => Enum.sort(calls), "value_idle" => Enum.sort(idle)}
  end

  @doc """
  The three programs solved by the reference engine, as written, each
  over the values the one before answered: the reader's answer.
  """
  @spec reference(%{String.t() => [list()]}) :: %{String.t() => [list()]}
  def reference(inputs) do
    {:ok, from_a} = solve(StageA, inputs)
    {:ok, from_b} = solve(StageB, Map.merge(inputs, from_a))
    {:ok, answer} = solve(Reader, inputs |> Map.merge(from_a) |> Map.merge(from_b))
    answer
  end

  @doc "One of the programs solved by the reference engine over typed rows."
  @spec solve(module(), %{String.t() => [list()]}) :: {:ok, %{String.t() => [list()]}}
  def solve(module, inputs) do
    program = Herbrand.Link.link!(module)
    read = for name <- Herbrand.Program.manifest!(program).inputs, do: name.name
    Herbrand.Reference.solve(Herbrand.Test.Answers.check!(program), Map.take(inputs, read))
  end
end
