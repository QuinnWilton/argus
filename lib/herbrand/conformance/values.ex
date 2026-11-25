defmodule Herbrand.Conformance.Values do
  @moduledoc false

  # The conformance cases of union values and lists
  # (`docs/herbrand/semantics.md`, "Values" and "Terms").
  #
  # FlowLog's text spells neither, so each case's program is a rule module
  # (`Herbrand.Rules`) defined here, and a case names its module where the
  # other cases hold text. The modules are the surface as an author writes
  # it: a case that fails shows the rule that was meant.

  alias Herbrand.Conformance.Case

  defmodule Base do
    @moduledoc false
    use Herbrand.Rules, library: true

    type shape :: circle(r: number) | square(side: number) | dot()
    type names :: list(symbol)
    type path :: here() | via(step: symbol, rest: path)

    input n(x: number)
    input edge(x: symbol, y: symbol)
  end

  defmodule Made do
    @moduledoc false
    use Herbrand.Rules, library: true

    include Herbrand.Conformance.Values.Base

    relation made(tag: symbol, shape: shape)

    rule made("c", {:circle, x}), do: n(x)

    rule made("s", {:square, x}) do
      n(x)
      x < 3
    end

    rule made("d", {:dot}), do: n(1)
  end

  defmodule Equal do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation made(tag: symbol, shape: shape)
    relation same(a: symbol, b: symbol)

    rule made("a", {:circle, x}), do: n(x)
    rule made("b", {:circle, x}), do: n(x)
    rule made("c", {:square, x}), do: n(x)
    rule made("d", {:dot}), do: n(_)

    rule same(a, b) do
      made(a, v)
      made(b, v)
      a < b
    end

    output made
    output same
  end

  defmodule Lists do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation run(k: number, list: names)
    relation other(k: number, list: names)
    relation agree(k: number, j: number)
    relation empty(k: number)

    rule run(0, []), do: n(0)

    rule run(k + 1, ["x" | l]) do
      run(k, l)
      n(k)
    end

    fact other(1, ["x"])
    fact other(2, ["x", "x"])
    fact other(9, ["y"])

    rule agree(k, j) do
      run(k, l)
      other(j, l)
    end

    rule empty(k), do: run(k, [])

    output run
    output agree
    output empty
  end

  defmodule Recursive do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation walk(to: symbol, path: path)
    relation back(to: symbol, before: symbol)

    rule walk("a", {:here}), do: edge("a", _)

    rule walk(y, {:via, y, p}) do
      walk(x, p)
      edge(x, y)
    end

    rule back(x, y), do: walk(x, {:via, _, {:via, y, _}})

    output walk
    output back
  end

  defmodule Built do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    type boxed :: box(inner: shape, size: record(w: number, h: number))

    relation out(x: number, box: boxed)
    relation twice(x: number, a: shape, b: shape)
    relation two(x: number)

    rule out(x, {:box, {:circle, x + 1}, {x, x * 2}}), do: n(x)

    rule twice(x, v, v) do
      n(x)
      v = {:square, x}
    end

    rule two(x) do
      twice(x, a, _)
      a = {:square, 2}
    end

    output out
    output twice
    output two
  end

  defmodule Total do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation made(tag: symbol, shape: shape)
    relation other(tag: symbol, x: number)
    relation unequal(x: number)
    relation never(x: number)
    relation part(x: symbol, shape: shape)

    rule made("c", {:circle, x}), do: n(x)

    rule other(t, x) do
      made(t, v)
      n(x)
      v != {:square, x}
    end

    rule unequal(x) do
      made(_, v)
      n(x)
      v != {:circle, x}
    end

    rule never(x) do
      n(x)
      made(_, {:square, x})
    end

    rule part(x, {:circle, to_number(x)}), do: edge(x, _)

    output other
    output unequal
    output never
    output part
  end

  defmodule Matched do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Made

    relation radius(tag: symbol, r: number)
    relation kind(tag: symbol, kind: symbol)

    rule radius(t, r) do
      made(t, v)
      v = {:circle, r}
    end

    rule kind(t, "circle") do
      made(t, v)
      v = {:circle, _}
    end

    rule kind(t, "dot") do
      made(t, v)
      v = {:dot}
    end

    rule kind(t, "square") do
      made(t, v)
      {:square, _} = v
    end

    output radius
    output kind
  end

  defmodule Cells do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation named(tag: symbol, list: names)
    relation first(tag: symbol, head: symbol)
    relation exactly_two(tag: symbol)
    relation second(tag: symbol, x: symbol)
    relation empty(tag: symbol)
    relation rest(tag: symbol, rest: names)

    rule named("e", []), do: n(0)
    rule named("one", ["a"]), do: n(0)
    rule named("two", ["a", "b"]), do: n(0)
    rule named("three", ["a", "b", "c"]), do: n(0)

    rule first(t, h), do: named(t, [h | _])
    rule exactly_two(t), do: named(t, [_, _])
    rule second(t, x), do: named(t, [_, x | _])
    rule empty(t), do: named(t, [])
    rule rest(t, r), do: named(t, [_ | r])

    output first
    output exactly_two
    output second
    output empty
    output rest
  end

  defmodule Arguments do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Made

    relation taken(tag: symbol, r: number)
    relation found(x: number)
    relation dotted(tag: symbol)
    relation exact(tag: symbol)

    rule taken(t, r), do: made(t, {:circle, r})

    rule found(x) do
      n(x)
      made(_, {:square, x})
    end

    rule dotted(t), do: made(t, {:dot})
    rule exact(t), do: made(t, {:circle, 2})

    output taken
    output found
    output dotted
    output exact
  end

  defmodule Negated do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Made

    relation no_square(x: number)
    relation below(x: number)
    relation lone(tag: symbol)
    relation unseen(x: number)

    rule no_square(x) do
      n(x)
      not made("s", {:square, x})
    end

    rule below(x) do
      n(x)
      n(y)
      x < y
      not made(_, {:square, y})
    end

    rule lone(t) do
      made(t, _)
      not made(t, {:square, _})
    end

    rule unseen(x) do
      n(x)
      not made("c", {:dot})
    end

    output no_square
    output below
    output lone
    output unseen
  end

  defmodule Apart do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Made

    relation round(tag: symbol)
    relation other(tag: symbol, x: number)
    relation walk(to: symbol, path: path)
    relation deep(to: symbol)

    # Of no such constructor, whatever its field holds.
    rule round(t) do
      made(t, shape)
      shape != {:square, _}
      {:dot} != shape
    end

    # Of the constructor, with another field than the one given.
    rule other(t, x) do
      made(t, shape)
      n(x)
      shape != {:circle, x}
      shape != {:dot}
    end

    rule walk(a, {:here}), do: edge(a, _)

    # Inside the recursion that builds the value it tests, where a
    # negated relation would not stratify.
    rule walk(b, {:via, b, path}) do
      walk(a, path)
      edge(a, b)
      path != {:via, _, {:via, _, _}}
    end

    rule deep(to), do: walk(to, {:via, _, {:via, _, _}})

    output round
    output other
    output walk
    output deep
  end

  defmodule ApartList do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation held(names: names)
    relation full(k: number)

    rule held(["x"]), do: n(_)

    rule full(k) do
      n(k)
      held(names)
      names != [_ | _]
    end

    output full
  end

  defmodule Unbound do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation pair(a: shape, b: shape)
    relation bad(x: number)

    rule pair({:circle, x}, {:circle, x}), do: n(x)

    rule bad(x) do
      n(x)
      not pair({:circle, y}, {:circle, y})
    end

    output bad
  end

  defmodule Computed do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Made

    relation no_triple(x: number)

    rule no_triple(x) do
      n(x)
      not made(_, {:circle, x * 3})
    end

    output no_triple
  end

  defmodule Ordered do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Made

    relation before(a: symbol, b: symbol)

    rule before(a, b) do
      made(a, v)
      made(b, w)
      v < w
    end

    output before
  end

  defmodule Least do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation least(tag: symbol, shape: min(shape))

    rule least("a", {:circle, x}), do: n(x)

    output least
  end

  defmodule Unknown do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation made(tag: symbol, shape: shape)

    rule made("t", {:triangle, x}), do: n(x)

    output made
  end

  defmodule Misfit do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation made(tag: symbol, shape: shape)

    rule made("c", {:circle, "one"}), do: n(_)

    output made
  end

  defmodule TwoLists do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    type tags :: list(symbol)

    relation named(list: names)
    relation tagged(list: tags)
    relation same(x: number)

    rule named(["x"]), do: n(_)
    rule tagged(["x"]), do: n(_)

    rule same(1) do
      named(l)
      tagged(l)
    end

    output same
  end

  defmodule Twice do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    # `circle` is `shape`'s too, and `dot` with another field.
    type solid :: cube(side: number) | circle(r: number) | dot(at: number)

    relation flat(x: number, shape: shape)
    relation ball(x: number, solid: solid)

    rule flat(x, {:circle, x}), do: n(x)
    rule flat(0, {:dot}), do: n(_)
    rule ball(x, {:circle, x}), do: n(x)
    rule ball(0, {:dot, x}), do: n(x)

    relation round(of: symbol, x: number)

    rule round("shape", x) do
      flat(x, s)
      s != {:dot}
    end

    rule round("solid", x) do
      ball(_, s)
      s = {:dot, x}
    end

    output flat
    output ball
    output round
  end

  defmodule Unplaced do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    type solid :: cube(side: number) | circle(r: number)

    relation out(x: number)

    rule out(x) do
      n(x)
      {:circle, x} != {:circle, 1}
    end

    output out
  end

  defmodule Reserved do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation shape__circle(x: number)

    rule shape__circle(x), do: n(x)

    output shape__circle
  end

  defmodule Counted do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation made(tag: symbol, shape: shape)
    relation shapes(k: number)
    relation circles(tag: symbol, k: number)
    relation any_circle(tag: symbol, k: number)

    rule made("a", {:circle, x}), do: n(x)
    rule made("b", {:circle, 1}), do: n(1)
    rule made("b", {:square, 1}), do: n(1)
    rule made("s", {:square, 2}), do: n(1)

    rule shapes(k) do
      n(1)
      k = count(made(shape: v))
    end

    rule circles(t, k) do
      made(t, _)
      k = count(made(t, {:circle, r}))
    end

    rule any_circle(t, k) do
      made(t, _)
      k = count(made(t, {:circle, _}))
    end

    output shapes
    output circles
    output any_circle
  end

  defmodule Records do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    type axis :: record(size: number, name: symbol)
    type axes :: list(axis)
    type sized :: record(n: number, names: names)

    relation shaped(tag: symbol, axes: axes)
    relation first_axis(tag: symbol, size: number, name: symbol)
    relation whole(tag: symbol, axis: axis)
    relation second_name(tag: symbol, name: symbol)
    relation packed(tag: symbol, sized: sized)
    relation unpacked(tag: symbol, name: symbol)
    relation again(tag: symbol, axes: axes)

    rule shaped("m", [{x, "rows"}, {x + 1, "cols"}]), do: n(x)

    rule first_axis(t, s, nm), do: shaped(t, [{s, nm} | _])
    rule whole(t, a), do: shaped(t, [_, a])

    rule second_name(t, nm) do
      whole(t, a)
      a = {_, nm}
    end

    rule packed(t, {s, [nm]}), do: first_axis(t, s, nm)

    rule unpacked(t, nm) do
      packed(t, p)
      p = {_, [nm | _]}
    end

    rule again(t, [a, a]), do: whole(t, a)

    output shaped
    output first_axis
    output second_name
    output unpacked
    output again
  end

  defmodule Flags do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    type flag :: set(on: bool) | unset()

    relation held(x: number, flag: flag)
    relation on(x: number)
    relation same(x: number, y: number)

    rule held(x, {:set, true}) do
      n(x)
      x < 2
    end

    rule held(x, {:set, false}) do
      n(x)
      x > 1
    end

    rule on(x), do: held(x, {:set, true})

    rule same(x, y) do
      held(x, f)
      held(y, f)
      x < y
    end

    output on
    output same
  end

  defmodule Forward do
    @moduledoc false
    use Herbrand.Rules

    type sized :: record(n: number, labels: labels)
    type labels :: list(label)
    type label :: plain(text: symbol) | numbered(text: symbol, at: sized)

    input n(x: number)
    relation packed(x: number, sized: sized)
    relation out(x: number, text: symbol)

    rule packed(x, {x, [{:plain, "a"}, {:numbered, "b", {x, []}}]}), do: n(x)

    rule out(x, text) do
      packed(x, p)
      p = {_, [_, {:numbered, text, {x, []}}]}
    end

    output out
  end

  defmodule Levels do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation seed(tag: symbol, shape: shape)
    relation has_circle(x: number)
    relation late(tag: symbol, shape: shape)
    relation all_circles(tag: symbol, x: number)
    relation missing(x: number)
    relation again(tag: symbol, shape: shape)
    relation agree(a: symbol, b: symbol)

    rule seed("a", {:circle, x}) do
      n(x)
      x < 2
    end

    rule has_circle(x), do: seed(_, {:circle, x})

    rule late("b", {:circle, x}) do
      n(x)
      not has_circle(x)
    end

    rule all_circles(t, x), do: seed(t, {:circle, x})
    rule all_circles(t, x), do: late(t, {:circle, x})

    rule missing(x) do
      n(x)
      not late(_, {:circle, x})
    end

    rule again("c", {:circle, x}), do: missing(x)

    rule agree(a, b) do
      seed(a, v)
      again(b, v)
    end

    output has_circle
    output all_circles
    output missing
    output agree
  end

  defmodule Settled do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation start(x: symbol, shape: shape)
    relation boosted(x: symbol)
    relation hop(x: symbol, y: symbol)
    relation dist(x: symbol, d: min(number))
    relation tagged(x: symbol, shape: shape)
    relation echo(x: symbol, shape: shape)
    relation tagged_out(x: symbol, d: number)

    rule start("b", {:circle, 0}), do: edge("b", _)
    rule boosted(x), do: start(x, {:circle, _})

    rule hop(x, y) do
      edge(y, x)
      boosted(y)
    end

    rule dist("a", 0), do: edge("a", _)

    rule dist(y, d + 1) do
      dist(x, d)
      edge(x, y)
    end

    rule dist(y, 0) do
      dist(x, _)
      hop(x, y)
    end

    rule tagged(x, {:circle, d}), do: dist(x, d)
    rule echo(x, v), do: tagged(x, v)
    rule tagged(x, v), do: echo(x, v)

    rule tagged_out(x, d), do: tagged(x, {:circle, d})

    output tagged_out
  end

  defmodule Facts do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation known(tag: symbol, path: path)
    relation out(tag: symbol, path: path)
    relation deep(tag: symbol, step: symbol)

    fact known("x", {:via, "s", {:here}})
    fact known("y", {:here})

    rule out(t, p) do
      known(t, p)
      edge(_, _)
    end

    rule deep(t, s), do: out(t, {:via, s, {:here}})

    output out
    output deep
  end

  defmodule Given do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    input given(tag: symbol, shape: shape)
    relation radius(tag: symbol, r: number)

    rule radius(t, r), do: given(t, {:circle, r})

    output radius
  end

  defmodule GivenBuilt do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    input given(tag: symbol, path: path)
    relation walked(tag: symbol, path: path)
    relation same(built: symbol, given: symbol)
    relation inner(tag: symbol, step: symbol)

    rule walked(t, {:via, s, p}) do
      given(t, p)
      edge(s, _)
    end

    rule same(a, b) do
      walked(a, v)
      given(b, v)
    end

    rule inner(t, s), do: given(t, {:via, _, {:via, s, _}})

    output walked
    output same
    output inner
  end

  # A float inside a value: a given one's id is computed where the rows
  # are given, and a built one's by the engine, from the float's bits.
  defmodule GivenFloats do
    @moduledoc false
    use Herbrand.Rules

    type reading :: at(x: f64) | pair(low: f32, high: f64) | none()

    input given(tag: symbol, reading: reading)
    input level(tag: symbol, x: f64)
    input narrow(tag: symbol, x: f32)

    relation built(tag: symbol, reading: reading)
    relation same(built: symbol, given: symbol)

    rule built(t, {:at, x}), do: level(t, x)

    rule built(t, {:pair, low, x + 0.5}) do
      narrow(t, low)
      level(t, x)
    end

    rule same(a, b) do
      built(a, v)
      given(b, v)
    end

    output built
    output same
  end

  defmodule GivenLists do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    input listed(tag: symbol, names: names)
    relation first(tag: symbol, name: symbol)
    relation longer(tag: symbol, names: names)
    relation absent(tag: symbol)

    rule first(t, h), do: listed(t, [h | _])
    rule longer(t, ["z" | l]), do: listed(t, l)

    rule absent(t) do
      listed(t, _)
      not listed(_, [t | _])
    end

    output first
    output longer
    output absent
  end

  defmodule Preferred do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation pick(tag: symbol, shape: shape), prefer: [by: [:tag]]
    relation dots(tag: symbol)

    rule pick(t, {:circle, x}) do
      edge(t, _)
      n(x)
      x < 2
    end

    rule pick(t, {:dot}), tier: 1 do
      edge(_, t)
    end

    rule dots(t), do: pick(t, {:dot})

    output pick
    output dots
  end

  defmodule Witnessed do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    relation near(shape: shape, d: min(number), via: witness(symbol))
    relation least(r: number, via: symbol)

    rule near({:circle, 1}, d, t) do
      edge(t, _)
      d = strlen(t)
    end

    rule least(r, t), do: near(shape: {:circle, r}, via: t)

    output near
    output least
  end

  defmodule Instances do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    component Wrap do
      relation item(x: number)
      relation wrapped(shape: shape)
      relation inner(x: number)

      rule wrapped({:circle, x}), do: item(x)
      rule inner(x), do: wrapped({:circle, x})
    end

    instance one = Wrap
    instance two = Wrap

    relation both(x: number)

    rule one.item(x), do: n(x)
    rule two.item(x + 100), do: n(x)
    rule both(x), do: one.inner(x)
    rule both(x), do: two.inner(x)

    output both
    output one.wrapped
  end

  defmodule Nominal do
    @moduledoc false
    use Herbrand.Rules

    type site_id :: subtype(symbol)
    type call :: at(site: site_id)

    input site(id: site_id)
    relation calls(call: call)
    relation back(id: site_id)

    rule calls({:at, s}), do: site(s)
    rule back(s), do: calls({:at, s})

    output back
  end

  defmodule NominalCompared do
    @moduledoc false
    use Herbrand.Rules

    type site_id :: subtype(symbol)
    type place :: at(site: site_id) | nowhere()

    input placed(name: symbol, place: place)
    input text(text: symbol)

    # The term is never built: a string is compared in the field, as a
    # column of the subtype joins a column of its parent.
    relation elsewhere(name: symbol, text: symbol)

    rule elsewhere(n, t) do
      placed(n, p)
      text(t)
      p != {:at, t}
    end

    relation unplaced(text: symbol)
    rule unplaced(t), do: text(t) and not placed(_, {:at, t})

    output elsewhere
    output unplaced
  end

  defmodule Sealed do
    @moduledoc false
    use Herbrand.Rules

    type name :: subtype(symbol), made_by: [spelled, default]
    type target :: named(name: name) | unknown()

    input known(name: name)
    input raw(text: symbol)

    # A fact states a name, and its relation is no maker.
    relation stated(name: name)
    fact stated("written")

    # A maker's rule writes a name as a constant.
    relation default(name: name)
    rule default("fallback"), do: raw("dynamic")

    # The one relation that reads a string as a name: `"dynamic"` is none.
    relation spelled(text: symbol, target: target), inline: true

    rule spelled(text, t) do
      text != "dynamic"
      t = {:named, as(text, name)}
    end

    rule spelled(text, t) do
      text = "dynamic"
      t = {:unknown}
    end

    relation target(target: target)
    rule target({:named, n}), do: known(n)
    rule target(t), do: raw(text) and spelled(text, t)
    rule target({:named, n}), do: stated(n)
    rule target({:named, n}), do: default(n)

    # A column of the type joins a column of its parent.
    relation both(name: name)
    rule both(n), do: known(n) and raw(n)

    output target
    output both
  end

  defmodule Unsealed do
    @moduledoc false
    use Herbrand.Rules

    type name :: subtype(symbol), made_by: []

    input raw(text: symbol)
    relation named(name: name)
    rule named(as(text, name)), do: raw(text)
    output named
  end

  defmodule Unstated do
    @moduledoc false
    use Herbrand.Rules

    type name :: subtype(symbol), made_by: [stated]

    input raw(text: symbol)
    relation stated(name: name)
    relation named(name: name)
    rule named("written"), do: raw(_)
    output named
  end

  defmodule Closed do
    @moduledoc false
    use Herbrand.Rules

    type restart :: one_of("permanent", "transient", "temporary")

    input spec(name: symbol, restart: restart)
    input raw(name: symbol, text: symbol)
    relation lasting(name: symbol)
    relation all(name: symbol, restart: restart)

    rule lasting(n), do: spec(n, "permanent")
    rule all(n, r), do: spec(n, r)
    rule all(n, "temporary"), do: raw(n, "once")

    output lasting
    output all
  end

  defmodule ClosedCast do
    @moduledoc false
    use Herbrand.Rules

    type restart :: one_of("permanent", "transient", "temporary")

    input raw(name: symbol, text: symbol)
    relation all(name: symbol, restart: restart)

    rule all(n, as(t, restart)), do: raw(n, t)

    output all
  end

  defmodule ClosedComputed do
    @moduledoc false
    use Herbrand.Rules

    type restart :: one_of("permanent", "transient", "temporary")

    input spec(name: symbol, restart: restart)
    relation all(name: symbol, restart: restart)

    rule all(n, r <> "ly"), do: spec(n, r)

    output all
  end

  defmodule Misspelt do
    @moduledoc false
    use Herbrand.Rules

    type restart :: one_of("permanent", "transient", "temporary")

    input spec(name: symbol, restart: restart)
    relation lasting(name: symbol)

    rule lasting(n), do: spec(n, "permanet")

    output lasting
  end

  defmodule Read do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    type sized :: record(n: number, names: names)
    type held :: whole(sized: sized) | none()

    relation named(held: held, size: number), inline: true

    # Nothing in these rules binds `held`: the reader gives it, and its
    # column says which types the term's variables are of.
    rule named(held, 0) do
      held = {:whole, {_, names}}
      names = []
    end

    rule named(held, size) do
      held = {:whole, {size, names}}
      names != []
    end

    relation bare(sized: sized, size: number), inline: true

    # A record of the head's column, with no constructor to say its type.
    rule bare(sized, size) do
      sized = {size, []}
      size > 1
    end

    relation holds(held: held)
    relation sized(size: number)
    relation alone(size: number)

    rule alone(size) do
      holds({:whole, sized})
      bare(sized, size)
    end

    output alone

    rule holds({:whole, {x, []}}), do: n(x)
    rule holds({:whole, {x, [y]}}), do: edge(y, _) and n(x)
    rule holds({:none}), do: n(_)

    rule sized(size) do
      holds(held)
      named(held, size)
    end

    output sized
    output holds
  end

  defmodule Asked do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Values.Base

    type run :: list(symbol, max: 4)

    # A demand closed under tails: a list is joined by joining its tail.
    relation joining(left: run, right: run)
    rule joining(["a", "b"], ["c"]), do: n(1)
    rule joining(rest, right), do: joining([_ | rest], right)

    relation joined(left: run, right: run, whole: run), demand: [:left, :right]
    rule joined_asked(left, right), do: joining(left, right)
    rule joined([], right, right), do: joining([], right)
    rule joined([name | rest], right, [name | whole]), do: joined(rest, right, whole)
    output joined

    # A union's value as the key: its fields are the guard's to give.
    relation measured(shape: shape)
    rule measured({:circle, x}), do: n(x)
    rule measured({:dot}), do: n(1)

    relation area(shape: shape, size: number), demand: [:shape]
    rule area_asked(shape), do: measured(shape)
    rule area({:circle, r}, 3 * r * r), do: r > 0
    rule area({:square, side}, side * side), do: side > 0
    fact area({:dot}, 0)
    output area
  end

  defp c(name, rules, features, module, inputs, expect, pins \\ %{}) do
    %Case{
      name: name,
      rules: rules,
      features: [:values | features],
      program: module,
      inputs: inputs,
      expect: expect,
      pins: pins
    }
  end

  @numbers %{"n" => [[1], [2]], "edge" => []}
  @three %{"n" => [[1], [2], [3]], "edge" => []}
  @chain %{"n" => [], "edge" => [["a", "b"], ["b", "c"]]}

  @doc "The cases, in the order of the semantics."
  @spec all() :: [Case.t()]
  def all do
    [
      c(
        "a union value is its constructor and its fields, and two of one spelling are one value",
        ~w[value.union value.equal build.term],
        [],
        Equal,
        @numbers,
        {:ok,
         %{
           "made" => [
             ["a", {:circle, 1}],
             ["a", {:circle, 2}],
             ["b", {:circle, 1}],
             ["b", {:circle, 2}],
             ["c", {:square, 1}],
             ["c", {:square, 2}],
             ["d", {:dot}]
           ],
           "same" => [["a", "b"]]
         }}
      ),
      c(
        "a list is empty or a head and a tail, and two lists of the same elements are one value",
        ~w[value.list value.equal],
        [:lists, :recursion, :facts],
        Lists,
        %{"n" => [[0], [1], [2]], "edge" => []},
        {:ok,
         %{
           "run" => [[0, []], [1, ["x"]], [2, ["x", "x"]], [3, ["x", "x", "x"]]],
           "agree" => [[1, 1], [2, 2]],
           "empty" => [[0]]
         }}
      ),
      c(
        "two list types of one element type are two types",
        ~w[value.list],
        [:lists],
        TwoLists,
        @numbers,
        {:rejected, "H0401"}
      ),
      c(
        "a value holds values of its own type, built round by round",
        ~w[value.recursive model.rounds],
        [:recursion],
        Recursive,
        @chain,
        {:ok,
         %{
           "walk" => [
             ["a", {:here}],
             ["b", {:via, "b", {:here}}],
             ["c", {:via, "c", {:via, "b", {:here}}}]
           ],
           "back" => [["c", "b"]]
         }}
      ),
      c(
        "a value has no order",
        ~w[value.compare],
        [],
        Ordered,
        @numbers,
        {:rejected, "H1110"}
      ),
      c(
        "a value is no lattice value",
        ~w[value.compare lattice.keeps],
        [],
        Least,
        @numbers,
        {:rejected, "H1110"}
      ),
      c(
        "a term names a constructor the program declares",
        ~w[value.union],
        [],
        Unknown,
        @numbers,
        {:rejected, "H1107"}
      ),
      c(
        "a term's field holds a value of the field's type",
        ~w[value.union],
        [],
        Misfit,
        @numbers,
        {:rejected, "H1109"}
      ),
      c(
        "two unions may declare a constructor of one name, and a term is of the union its place holds",
        ~w[value.union],
        [],
        Twice,
        @numbers,
        {:ok,
         %{
           "flat" => [[0, {:dot}], [1, {:circle, 1}], [2, {:circle, 2}]],
           "ball" => [[0, {:dot, 1}], [0, {:dot, 2}], [1, {:circle, 1}], [2, {:circle, 2}]],
           "round" => [["shape", 1], ["shape", 2], ["solid", 1], ["solid", 2]]
         }}
      ),
      c(
        "a term of a name two unions declare is of one of them, which its place says",
        ~w[value.union],
        [],
        Unplaced,
        @numbers,
        {:rejected, "H1111"}
      ),
      c(
        "no relation is named as a constructor's relations are",
        ~w[value.union],
        [],
        Reserved,
        @numbers,
        {:rejected, "H1115"}
      ),
      c(
        "a term in a head is the value it spells, computed fields, records and inner terms included",
        ~w[build.term rule.equality],
        [:head_expression, :tuple],
        Built,
        @numbers,
        {:ok,
         %{
           "out" => [
             [1, {:box, {:circle, 2}, {1, 2}}],
             [2, {:box, {:circle, 3}, {2, 4}}]
           ],
           "twice" => [[1, {:square, 1}, {:square, 1}], [2, {:square, 2}, {:square, 2}]],
           "two" => [[2]]
         }}
      ),
      c(
        "a term that is only compared derives nothing, and a value nothing built is in no row",
        ~w[build.total partial.no-row],
        [:partial],
        Total,
        %{"n" => [[1], [2]], "edge" => [["7", "a"], ["a", "b"]]},
        {:ok,
         %{
           "other" => [["c", 1], ["c", 2]],
           "unequal" => [[1], [2]],
           "never" => [],
           "part" => [["7", {:circle, 7}]]
         }}
      ),
      c(
        "a term matched with a value binds its fields, and another constructor matches nothing",
        ~w[match.term match.wildcard],
        [],
        Matched,
        @three,
        {:ok,
         %{
           "radius" => [["c", 1], ["c", 2], ["c", 3]],
           "kind" => [["c", "circle"], ["d", "dot"], ["s", "square"]]
         }}
      ),
      c(
        "the empty list matches no head and tail, and a list of two elements matches no other length",
        ~w[match.term match.wildcard value.list],
        [:lists],
        Cells,
        %{"n" => [[0]], "edge" => []},
        {:ok,
         %{
           "first" => [["one", "a"], ["three", "a"], ["two", "a"]],
           "exactly_two" => [["two"]],
           "second" => [["three", "b"], ["two", "b"]],
           "empty" => [["e"]],
           "rest" => [["one", []], ["three", ["b", "c"]], ["two", ["b"]]]
         }}
      ),
      c(
        "a term as an atom's argument reads the rows whose column holds a value it spells",
        ~w[match.atom rule.atom],
        [],
        Arguments,
        @three,
        {:ok,
         %{
           "taken" => [["c", 1], ["c", 2], ["c", 3]],
           "found" => [[1], [2]],
           "dotted" => [["d"]],
           "exact" => [["c"]]
         }}
      ),
      c(
        "a negated atom's term tests the values it is given, and `_` in it matches any",
        ~w[match.negated negation.absent],
        [:negation],
        Negated,
        @three,
        {:ok,
         %{
           "no_square" => [[3]],
           "below" => [[1], [2]],
           "lone" => [["c"], ["d"]],
           "unseen" => [[1], [2], [3]]
         }}
      ),
      c(
        "a value is apart from a term with `_` in it where the term does not spell it",
        ~w[match.apart match.wildcard],
        [:recursion],
        Apart,
        %{"n" => [[1], [2]], "edge" => [["a", "b"], ["b", "c"], ["c", "d"]]},
        {:ok,
         %{
           "round" => [["c"]],
           "other" => [["c", 1], ["c", 2], ["s", 1], ["s", 2]],
           "walk" => [
             ["a", {:here}],
             ["b", {:here}],
             ["b", {:via, "b", {:here}}],
             ["c", {:here}],
             ["c", {:via, "c", {:here}}],
             ["c", {:via, "c", {:via, "b", {:here}}}],
             ["d", {:via, "d", {:here}}],
             ["d", {:via, "d", {:via, "c", {:here}}}]
           ],
           "deep" => [["c"], ["d"]]
         }}
      ),
      c(
        "a key a demanded relation's head takes apart is asked for whole, and gives the head's variables their values",
        ~w[demand.value demand.guard match.term],
        [:demand, :lists, :recursion, :facts, :arithmetic],
        Asked,
        @numbers,
        {:ok,
         %{
           "joined" => [
             [[], ["c"], ["c"]],
             [["a", "b"], ["c"], ["a", "b", "c"]],
             [["b"], ["c"], ["b", "c"]]
           ],
           "area" => [[{:dot}, 0], [{:circle, 1}, 3], [{:circle, 2}, 12]]
         }}
      ),
      c(
        "`_` in a list that `!=` compares is still a value nothing gives",
        ~w[match.apart],
        [:lists],
        ApartList,
        @numbers,
        {:rejected, "H0604"}
      ),
      c(
        "a term of a negated atom has no computed field",
        ~w[match.negated],
        [:negation],
        Computed,
        @numbers,
        {:rejected, "H0610"}
      ),
      c(
        "a term of a negated atom binds no variable",
        ~w[match.negated],
        [:negation],
        Unbound,
        @numbers,
        {:rejected, "H0612"}
      ),
      c(
        "a count over a column of values counts values, and over a term its named fields",
        ~w[aggregate.distinct value.equal match.atom],
        [:aggregate, :count],
        Counted,
        @numbers,
        {:ok,
         %{
           "shapes" => [[4]],
           "circles" => [["a", 2], ["b", 1], ["s", 0]],
           "any_circle" => [["a", 1], ["b", 1], ["s", 0]]
         }}
      ),
      c(
        "a record holds a list, and a list's element is a record, each matched in place",
        ~w[value.tuple value.list tuple.build match.term],
        [:lists, :tuple, :head_expression],
        Records,
        %{"n" => [[2]], "edge" => []},
        {:ok,
         %{
           "shaped" => [["m", [{2, "rows"}, {3, "cols"}]]],
           "first_axis" => [["m", 2, "rows"]],
           "second_name" => [["m", "cols"]],
           "unpacked" => [["m", "rows"]],
           "again" => [["m", [{3, "cols"}, {3, "cols"}]]]
         }}
      ),
      c(
        "a constructor's field may be a boolean",
        ~w[value.union boolean.values],
        [:boolean],
        Flags,
        @three,
        {:ok, %{"on" => [[1]], "same" => [[2, 3]]}}
      ),
      c(
        "a record names a list declared after it, whose elements hold the record",
        ~w[value.recursive value.tuple],
        [:lists, :tuple],
        Forward,
        %{"n" => [[1], [2]]},
        {:ok, %{"out" => [[1, "b"], [2, "b"]]}}
      ),
      c(
        "a value built after a negation is the value built before it, and is read after it",
        ~w[negation.stratified match.term build.term],
        [:negation],
        Levels,
        @three,
        {:ok,
         %{
           "has_circle" => [[1]],
           "all_circles" => [["a", 1], ["b", 2], ["b", 3]],
           "missing" => [[1]],
           "agree" => [["a", "c"]]
         }}
      ),
      c(
        "a value built from a lattice's final value holds no value the lattice passed through",
        ~w[lattice.readers lattice.rounds build.term],
        [:lattice, :min, :recursion, :lattice_read],
        Settled,
        %{"n" => [], "edge" => [["a", "b"], ["b", "c"], ["c", "d"], ["d", "e"]]},
        {:ok, %{"tagged_out" => [["a", 0], ["b", 0], ["c", 1], ["d", 2], ["e", 3]]}}
      ),
      c(
        "a fact holds a value as written, and so does an output's row",
        ~w[value.boundary],
        [:facts],
        Facts,
        %{"n" => [], "edge" => [["a", "b"]]},
        {:ok,
         %{
           "out" => [["x", {:via, "s", {:here}}], ["y", {:here}]],
           "deep" => [["x", "s"]]
         }}
      ),
      c(
        "an input's row holds a value as written",
        ~w[value.boundary],
        [:inputs],
        Given,
        %{"n" => [], "edge" => [], "given" => [["a", {:circle, 3}], ["b", {:dot}]]},
        {:ok, %{"radius" => [["a", 3]]}}
      ),
      c(
        "a given value is the value a rule builds from the same contents, at any depth",
        ~w[value.given build.term match.term],
        [:inputs],
        GivenBuilt,
        %{
          "n" => [],
          "edge" => [["s", "x"]],
          "given" => [
            ["a", {:here}],
            ["b", {:via, "s", {:here}}],
            ["c", {:via, "t", {:via, "s", {:here}}}]
          ]
        },
        {:ok,
         %{
           "walked" => [
             ["a", {:via, "s", {:here}}],
             ["b", {:via, "s", {:via, "s", {:here}}}],
             ["c", {:via, "s", {:via, "t", {:via, "s", {:here}}}}]
           ],
           "same" => [["a", "b"]],
           "inner" => [["c", "s"]]
         }}
      ),
      c(
        "a given value that holds a float is the value a rule builds from the same float",
        ~w[value.given build.term],
        [:inputs, :floats],
        GivenFloats,
        %{
          "given" => [
            ["g", {:at, 1.5}],
            ["h", {:at, 0.1}],
            ["i", {:pair, 0.25, 2.0}],
            ["j", {:none}]
          ],
          "level" => [["l", 1.5], ["m", 2.25]],
          "narrow" => [["l", 0.25]]
        },
        {:ok,
         %{
           "built" => [
             ["l", {:at, 1.5}],
             ["l", {:pair, 0.25, 2.0}],
             ["m", {:at, 2.25}]
           ],
           "same" => [["l", "g"], ["l", "i"]]
         }}
      ),
      c(
        "a given list is taken apart, built upon and tested in a negation as a built one is",
        ~w[value.given match.term negation.stratified],
        [:inputs, :lists, :negation],
        GivenLists,
        %{
          "n" => [],
          "edge" => [],
          "listed" => [["a", []], ["b", ["x", "y"]], ["x", ["b"]]]
        },
        {:ok,
         %{
           "first" => [["b", "x"], ["x", "b"]],
           "longer" => [["a", ["z"]], ["b", ["z", "x", "y"]], ["x", ["z", "b"]]],
           "absent" => [["a"]]
         }}
      ),
      c(
        "a preference keeps the rows of a group's earliest tier, values and all",
        ~w[prefer.keeps build.term],
        [:prefer],
        Preferred,
        %{"n" => [[1], [2]], "edge" => [["a", "b"]]},
        {:ok, %{"pick" => [["a", {:circle, 1}], ["b", {:dot}]], "dots" => [["b"]]}}
      ),
      c(
        "a lattice relation's key may be a value, and its witness is the least of the best rows",
        ~w[witness.keeps match.atom],
        [:witness, :lattice, :min, :strings],
        Witnessed,
        %{"n" => [], "edge" => [["bb", "x"], ["c", "x"], ["a", "x"]]},
        {:ok, %{"near" => [[{:circle, 1}, 1, "a"]], "least" => [[1, "a"]]}}
      ),
      c(
        "each instance of a component builds and reads values of the program's one type",
        ~w[component.instance build.term],
        [:component, :head_expression],
        Instances,
        @numbers,
        {:ok,
         %{
           "both" => [[1], [2], [101], [102]],
           "one.wrapped" => [[{:circle, 1}], [{:circle, 2}]]
         }}
      ),
      c(
        "an inline rule takes apart a value its reader gives, at the type of its head's column",
        ~w[inline.reader match.term],
        [:inline, :lists, :tuple],
        Read,
        %{"n" => [[1], [2]], "edge" => [["a", "b"]]},
        {:ok,
         %{
           "sized" => [[0], [1], [2]],
           "alone" => [[2]],
           "holds" => [
             [{:none}],
             [{:whole, {1, []}}],
             [{:whole, {1, ["a"]}}],
             [{:whole, {2, []}}],
             [{:whole, {2, ["a"]}}]
           ]
         }}
      ),
      %Case{
        name: "a closed type holds strings: its members are what a program may write there",
        rules: ~w[value.closed],
        features: [:nominal_type],
        program: Closed,
        inputs: %{
          "spec" => [["a", "permanent"], ["b", "transient"]],
          "raw" => [["d", "once"], ["e", "other"]]
        },
        expect:
          {:ok,
           %{
             "lasting" => [["a"]],
             "all" => [
               ["a", "permanent"],
               ["b", "transient"],
               ["d", "temporary"]
             ]
           }}
      },
      %Case{
        name: "a given string that is no member of a closed type is refused where it is given",
        rules: ~w[value.closed input.refused],
        features: [:nominal_type, :inputs],
        program: Closed,
        inputs: %{
          "spec" => [["a", "permanent"], ["c", "given"]],
          "raw" => []
        },
        expect: {:refused, :bad_input}
      },
      %Case{
        name: "a cast of a value to a closed type is refused: it could be any string",
        rules: ~w[value.closed],
        features: [:nominal_type],
        program: ClosedCast,
        inputs: %{"raw" => []},
        expect: {:rejected, "H0508"}
      },
      %Case{
        name: "a computed string is refused where a closed type is held",
        rules: ~w[value.closed],
        features: [:nominal_type],
        program: ClosedComputed,
        inputs: %{"spec" => []},
        expect: {:rejected, "H0508"}
      },
      %Case{
        name: "a string that is no member of a closed type is refused where the type is held",
        rules: ~w[value.closed],
        features: [:nominal_type],
        program: Misspelt,
        inputs: %{"spec" => []},
        expect: {:rejected, "H0505"}
      },
      c(
        "a term that is only compared holds a string in a field of a nominal subtype",
        ~w[value.subtype value.union],
        [:nominal_type],
        NominalCompared,
        %{
          "placed" => [["a", {:at, "s1"}], ["b", {:nowhere}]],
          "text" => [["s1"], ["s2"]]
        },
        {:ok,
         %{
           "elsewhere" => [["a", "s2"], ["b", "s1"], ["b", "s2"]],
           "unplaced" => [["s2"]]
         }}
      ),
      %Case{
        name: "a sealed subtype's values are an input's, a fact's or its makers'",
        rules: ~w[value.sealed],
        features: [:nominal_type],
        program: Sealed,
        inputs: %{
          "known" => [["a"], ["b"]],
          "raw" => [["b"], ["c"], ["dynamic"]]
        },
        expect:
          {:ok,
           %{
             "target" => [
               [{:unknown}],
               [{:named, "a"}],
               [{:named, "b"}],
               [{:named, "c"}],
               [{:named, "fallback"}],
               [{:named, "written"}]
             ],
             "both" => [["b"]]
           }}
      },
      %Case{
        name: "a cast to a sealed subtype outside the relations that make it is refused",
        rules: ~w[value.sealed],
        features: [:nominal_type],
        program: Unsealed,
        inputs: %{"raw" => []},
        expect: {:rejected, "H0507"}
      },
      %Case{
        name:
          "a constant a rule writes into a sealed subtype outside the relations that make it is refused",
        rules: ~w[value.sealed],
        features: [:nominal_type],
        program: Unstated,
        inputs: %{"raw" => []},
        expect: {:rejected, "H0507"}
      },
      c(
        "a field of a nominal subtype holds its values, and gives them back as that type",
        ~w[value.subtype value.union],
        [:nominal_type],
        Nominal,
        %{"site" => [["s1"], ["s2"]]},
        {:ok, %{"back" => [["s1"], ["s2"]]}}
      )
    ]
  end
end
