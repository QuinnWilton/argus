defmodule Argus.Pipeline.ForwardersTest do
  @moduledoc """
  A module whose calls go through forwarding helpers is presented as
  the module with those calls written where the helpers are called
  (`Argus.Pipeline.Forwarders`).

  The property generates a chain of helpers between a function and a
  call of another module: each helper hands on its parameters and
  constants in an order of its own, and is a forwarder or one of the
  nearest things that is not (making a second call, doing something
  with the answer, exported, made a fun of). It holds no expected instruction: the
  module is compared with the one a person would write by hand with the
  forwarding helpers' calls put in place, by what every call site of
  every function is handed.

  A guard is not among the things that make a helper a function of its
  own here: the compiler drops one that every caller in the module
  passes (`when is_atom(p)` of a helper only ever handed `:alpha`), and
  the helper then does only forward. The property found that.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Extractor.CallSites
  alias Argus.Extractor.Identity
  alias Argus.Pipeline.Forwarders
  alias Argus.Test.FixtureSpread

  @target ForwardersTestTarget

  # ── Generators ─────────────────────────────────────────────────────

  # An argument a function hands on: one of its own parameters, by
  # position, or a constant.
  defp argument(0), do: constant()
  defp argument(arity), do: one_of([map(integer(0..(arity - 1)), &{:param, &1}), constant()])

  defp constant, do: map(member_of([:alpha, :beta, 7, 42, "text", nil, true]), &{:constant, &1})

  # A helper: how many parameters it takes, what it hands the next
  # function for each of that function's parameters, and what kind of
  # function it is.
  defp helper(next_arity) do
    gen all(
          arity <- integer(0..3),
          hands <- list_of(argument(arity), length: next_arity),
          kind <-
            frequency([
              {5, constant(:forwards)},
              {1, constant(:notes)},
              {1, constant(:wraps)},
              {1, constant(:exported)},
              {1, constant(:captured)}
            ])
        ) do
      %{arity: arity, hands: hands, kind: kind}
    end
  end

  # The chain from the entry down: the entry's parameters and what it
  # hands the first helper, each helper, and the arity of the other
  # module's function the last one calls.
  defp chain do
    gen all(
          target_arity <- integer(0..4),
          depth <- integer(1..3),
          helpers <- helpers(depth, target_arity),
          entry_arity <- integer(0..3),
          hands <- list_of(argument(entry_arity), length: hd(helpers).arity),
          place <- member_of([:tail, :bound, :twice])
        ) do
      distinct(%{entry: %{arity: entry_arity, hands: hands, place: place}, helpers: helpers})
    end
  end

  # Each constant of the chain made one of its own, in the kind drawn.
  # Where a function is only ever handed `:alpha` and also writes
  # `:alpha`, the compiler uses the parameter's register for both, and
  # the module written by hand then reads as handing on a parameter
  # where the presented one hands on the constant: the same program, and
  # no difference this property is about. The property found that.
  defp distinct(chain) do
    {entry_hands, next} = distinct(chain.entry.hands, 0)

    {helpers, _next} =
      Enum.map_reduce(chain.helpers, next, fn helper, next ->
        {hands, next} = distinct(helper.hands, next)
        {%{helper | hands: hands}, next}
      end)

    %{chain | entry: %{chain.entry | hands: entry_hands}, helpers: helpers}
  end

  defp distinct(hands, next) when is_list(hands) do
    Enum.map_reduce(hands, next, fn
      {:constant, value}, next when is_atom(value) -> {{:constant, :"c#{next}"}, next + 1}
      {:constant, value}, next when is_integer(value) -> {{:constant, 1000 + next}, next + 1}
      {:constant, _text}, next -> {{:constant, "text #{next}"}, next + 1}
      param, next -> {param, next}
    end)
  end

  # Built from the last helper up, since each hands what the next takes.
  defp helpers(depth, target_arity) do
    Enum.reduce(1..depth, constant({[], target_arity}), fn _step, built ->
      bind(built, fn {below, next_arity} ->
        map(helper(next_arity), fn helper -> {[helper | below], helper.arity} end)
      end)
    end)
    |> map(fn {helpers, _arity} -> helpers end)
  end

  # ── Sources ────────────────────────────────────────────────────────

  # The helpers that forward and so are read at their callers: the
  # longest run of forwarding helpers at the end of the chain.
  defp forwarding(helpers) do
    helpers |> Enum.reverse() |> Enum.take_while(&(&1.kind == :forwards)) |> length()
  end

  # The module as written: every helper a function.
  defp written(name, %{entry: entry, helpers: helpers}) do
    indexed = Enum.with_index(helpers)

    functions =
      for {helper, index} <- indexed do
        call = call_of(index + 1, length(helpers), spell(helper.hands))
        define(helper, index, call)
      end

    source(name, entry, call_of(0, length(helpers), spell(entry.hands)), indexed, functions)
  end

  # The module a person would write with the forwarding helpers' calls
  # in place: the last helper kept (or the entry) makes the other
  # module's call itself, handed what the helpers between would hand it.
  defp by_hand(name, %{entry: entry, helpers: helpers}) do
    kept = Enum.take(helpers, length(helpers) - forwarding(helpers))
    gone = Enum.drop(helpers, length(kept))
    indexed = Enum.with_index(kept)

    # What the last kept function hands, taken through each helper that
    # is gone.
    through = fn hands ->
      Enum.reduce(gone, hands, fn helper, handed ->
        Enum.map(helper.hands, fn
          {:param, k} -> Enum.at(handed, k)
          constant -> constant
        end)
      end)
    end

    target = fn hands -> "#{inspect(@target)}.go(#{spell(through.(hands))})" end

    functions =
      for {helper, index} <- indexed do
        call =
          if index + 1 == length(kept),
            do: target.(helper.hands),
            else: call_of(index + 1, length(helpers), spell(helper.hands))

        define(helper, index, call)
      end

    entry_call =
      if kept == [],
        do: target.(entry.hands),
        else: call_of(0, length(helpers), spell(entry.hands))

    source(name, entry, entry_call, indexed, functions)
  end

  defp source(name, entry, entry_call, indexed, functions) do
    captures =
      for {%{kind: :captured, arity: arity}, index} <- indexed,
          do: "def fun_#{index}, do: &helper_#{index}/#{arity}"

    body =
      case entry.place do
        :tail -> entry_call
        :bound -> "answer = #{entry_call}\n{answer, :done}"
        :twice -> "first = #{entry_call}\nsecond = #{entry_call}\n[first, second]"
      end

    """
    defmodule #{name} do
      @compile {:no_warn_undefined, #{inspect(@target)}}
      def entry(#{params(entry.arity)}) do
        #{body}
      end
      #{Enum.join(functions ++ captures, "\n")}
    end
    """
  end

  defp define(helper, index, call) do
    head = "helper_#{index}(#{params(helper.arity)})"

    case helper.kind do
      :exported -> "def #{head}, do: #{call}"
      :notes -> "defp #{head} do\n#{inspect(@target)}.note()\n#{call}\nend"
      :wraps -> "defp #{head}, do: {:made, #{call}}"
      _forwards_or_captured -> "defp #{head}, do: #{call}"
    end
  end

  defp call_of(index, count, arguments) when index < count, do: "helper_#{index}(#{arguments})"
  defp call_of(_index, _count, arguments), do: "#{inspect(@target)}.go(#{arguments})"

  defp params(arity), do: Enum.map_join(0..(arity - 1)//1, ", ", &"p#{&1}")

  defp spell(hands) do
    Enum.map_join(hands, ", ", fn
      {:param, k} -> "p#{k}"
      {:constant, value} -> inspect(value)
    end)
  end

  # ── Reading ────────────────────────────────────────────────────────

  defp disassembled(source) do
    # A generated helper need not use each parameter: the compiler's
    # warnings of that are not printed.
    {[{module, beam}], _warnings} = Code.with_diagnostics(fn -> Code.compile_string(source) end)
    :code.purge(module)
    :code.delete(module)
    {:ok, data} = BeamSpy.BeamFile.disassemble(beam)
    data
  end

  # What every call site of every function is handed, the module's own
  # name left out so that two modules compare.
  defp read(data) do
    own = data.module

    sites =
      for site <- CallSites.for_module(data), not generated?(site.func_id) do
        {callee, name, arity} = site.mfa

        handed =
          for k <- 0..(arity - 1)//1,
              do: Identity.key_identity(site.instrs, site.idx, {:x, k})

        callee = if callee == own, do: :own, else: callee
        {String.replace(site.func_id, inspect(own), "M"), {callee, name, arity}, handed}
      end

    functions = for {:function, name, arity, _, _} <- data.functions, do: {name, arity}
    {Enum.sort(functions), sites |> settle() |> Enum.sort()}
  end

  # A parameter every call in the module hands one constant is read as
  # that constant. The compiler knows as much of a private function and
  # writes either the register or the constant where the source names
  # the parameter, and not the same one in two compilations of what is
  # one program: `{"param", "1"}` and `{"literal", ":c1"}` are then the
  # same argument. The property found that, at two seeds in thirteen.
  defp settle(sites) do
    handed =
      for {_from, {:own, name, arity}, identities} <- sites,
          {identity, k} <- Enum.with_index(identities),
          reduce: %{} do
        acc ->
          Map.update(acc, {name, arity, k}, MapSet.new([identity]), &MapSet.put(&1, identity))
      end

    settled =
      for {from, callee, identities} <- sites do
        [_module, function] = String.split(from, ":", parts: 2)
        [name, arity] = String.split(function, "/")

        identities =
          for identity <- identities do
            with {"param", k} <- identity,
                 key = {String.to_atom(name), String.to_integer(arity), String.to_integer(k)},
                 [{"literal", _} = constant] <- handed |> Map.get(key, []) |> Enum.to_list() do
              constant
            else
              _ -> identity
            end
          end

        {from, callee, identities}
      end

    if settled == sites, do: sites, else: settle(settled)
  end

  # The functions the compiler adds spell the module's own name.
  defp generated?(func_id), do: func_id =~ ~r/:(__info__|module_info|-inlined-)/

  defp unique(prefix), do: "#{prefix}#{System.unique_integer([:positive])}"

  property "forwarding helpers are read as the calls they make, written in place" do
    check all(chain <- chain(), max_runs: Argus.Test.Runs.runs(150)) do
      written = disassembled(written(unique("Argus.ForwardersTest.Written"), chain))
      by_hand = disassembled(by_hand(unique("Argus.ForwardersTest.ByHand"), chain))

      assert read(Forwarders.present(written)) == read(by_hand)
      # The module written by hand holds no forwarding helper.
      assert Forwarders.present(by_hand) == Map.put(by_hand, :inlined, %{})
    end
  end

  # The fixtures' modules as they are disassembled, before presenting.
  defp fixtures do
    for module <- FixtureSpread.all(),
        path = :code.which(module),
        is_list(path),
        {:ok, data} <- [BeamSpy.BeamFile.disassemble(File.read!(path))],
        do: data
  end

  test "a fixture module presented is presented no further" do
    for data <- fixtures() do
      presented = Forwarders.present(data)
      assert Forwarders.summaries(presented) == %{}
      assert Forwarders.present(presented) == %{presented | inlined: %{}}
    end
  end

  test "no call is left of a fixture's function left out, and none left out is open" do
    some =
      for data <- fixtures(), presented = Forwarders.present(data), presented.inlined != %{} do
        defined = MapSet.new(presented.functions, fn {:function, n, a, _, _} -> {n, a} end)
        closed = Forwarders.closed(data)

        for {:function, name, arity, _, _} <- data.functions,
            not MapSet.member?(defined, {name, arity}) do
          assert MapSet.member?(closed, {name, arity})
        end

        for site <- CallSites.for_module(presented), not site.remote? do
          {_module, name, arity} = site.mfa
          assert MapSet.member?(defined, {name, arity}), "#{site.func_id} calls #{name}/#{arity}"
        end

        data.module
      end

    # The fixtures do hold forwarding helpers, or this checks nothing.
    assert some != []
  end
end
