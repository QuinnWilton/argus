defmodule Argus.Rules.Clientlib.Escape do
  @moduledoc """
  Exception escape along call paths. Seed `asked(site, site_func, func, raise)` and
  read `escapes`, `rescued`, or `escapes_through`, which identifies func's first call
  toward the raising site.
  Follow unguarded same-process paths up to 16 calls. For closures, fun references, and
  resolved applies, inspect the receiving call's try coverage or rescuing wrapper.
  Without a call site, a matching handler anywhere in the function suppresses escape.
  Detached processes are excluded.
  Check callers one level above func only if all are visible: no export or fun
  reference, and every call or closure-use site is covered.
  Limits: deeper caller handlers are not tracked; matching uses class and tag, not
  exact reasons; a handler returning on some paths and re-raising on others counts as
  handling. Requires `Argus.Rules.Clientlib.Imports`, `Argus.Rules.Clientlib.Exceptions`, and
  `Argus.Rules.Clientlib.RunsElsewhere`.
  """

  use Herbrand.Rules

  # The longest path followed down from the function asked about, in
  # calls. Both rules that lengthen a path stop at it: a raise further
  # down is not held to escape.
  @max_depth 16

  component Escape do
    relation asked(site: instr_id, site_func: func_id, func: func_id, raise: symbol)
    relation escapes_through(site: instr_id, func: func_id, raise: symbol, first: where)
    relation escapes(site: instr_id, func: func_id, raise: symbol)
    relation rescued(site: instr_id, func: func_id, raise: symbol)

    relation root(func: func_id, raise: symbol)

    rule root(f, r), do: asked(func: f, raise: r)

    rule runs_handed_guarded_asked(r), do: root(raise: r)

    # ── The path down ──

    @doc """
    The call at `call` hands `func` a fun that runs `callee` (a closure,
    a fun reference, an apply the facts resolve).
    """
    relation handed(func: func_id, callee: func_id, call: instr_id)

    rule handed(f, g, id), do: fun_handed(id: id, caller: f, callee: g)
    rule handed(f, g, id), do: resolved_apply(id, f, g)

    @doc """
    A passed fun is guarded if its receiving call is covered or its callee has a
    matching handler anywhere. The wrapper-level fallback is coarse because execution
    sites inside it are unknown.
    """
    relation runs_handed_guarded(call: instr_id, func: func_id, raise: symbol),
      demand: [:raise]

    rule runs_handed_guarded(c, f, r) do
      handed(func: f, call: c)
      site_takes(c, f, r)
    end

    rule runs_handed_guarded(c, f, r) do
      handed(func: f, call: c)
      call_instr(f, t, c)
      takes_somewhere(t, r)
    end

    @doc """
    A site-less same-process edge permits raise if any invoking call is unguarded, or
    if no call is known and f has no matching handler.
    """
    relation open_fun_edge(func: func_id, callee: func_id, raise: symbol),
      demand: [:raise]

    # `open_fun_edge` is asked for wherever `runs_handed_guarded` is.
    rule open_fun_edge_asked(raise), do: runs_handed_guarded_asked(raise)

    rule open_fun_edge(f, g, r) do
      handed(f, g, call)
      not call_instr(func: f, callee: g)
      not runs_handed_guarded(call, f, r)
      not starts_a_process(call)
      not runs_elsewhere(f, g)
    end

    rule open_fun_edge(f, g, r) do
      call_edge(f, g)
      not call_instr(func: f, callee: g)
      not handed(func: f, callee: g)
      not takes_somewhere(f, r)
      not runs_elsewhere(f, g)
    end

    @doc """
    An unguarded path from root to callee within sixteen calls, the shortest such path
    `depth` calls long. `first` is its initial call in the root; no handler on the path
    catches raise.
    """
    relation reaches(
               root: func_id,
               raise: symbol,
               callee: func_id,
               first: where,
               depth: min(number)
             )

    rule reaches(root: f, raise: r, callee: g, first: {:at, call}, depth: 1) do
      root(f, r)
      call_instr(f, g, call)
      not site_takes(call, f, r)
    end

    rule reaches(root: f, raise: r, callee: g, first: {:nowhere}, depth: 1) do
      root(f, r)
      open_fun_edge(f, g, r)
    end

    rule reaches(root: f, raise: r, callee: h, first: first, depth: d + 1) do
      reaches(root: f, raise: r, callee: g, first: first, depth: d)
      d < @max_depth
      call_instr(g, h, call)
      not site_takes(call, g, r)
    end

    rule reaches(root: f, raise: r, callee: h, first: first, depth: d + 1) do
      reaches(root: f, raise: r, callee: g, first: first, depth: d)
      d < @max_depth
      open_fun_edge(g, h, r)
    end

    # ── The callers up ──

    @doc """
    `func` has an incoming path without a matching handler, or an externally accessible
    path through an export or function reference.
    """
    relation called_unguarded(func: func_id, raise: symbol)

    rule called_unguarded(f, r) do
      root(f, r)
      call_instr(h, f, c)
      not site_takes(c, h, r)
    end

    rule called_unguarded(f, r) do
      root(f, r)
      api_export(f)
    end

    rule called_unguarded(f, r) do
      root(f, r)
      fun_ref(callee: f)
    end

    rule called_unguarded(f, r) do
      root(f, r)
      handed(h, f, c)
      not runs_handed_guarded(c, h, r)
    end

    rule called_unguarded(f, r) do
      root(f, r)
      handed(callee: f, call: c)
      starts_a_process(c)
    end

    rule called_unguarded(f, r) do
      root(f, r)
      call_edge(h, f)
      runs_elsewhere(h, f)
    end

    rule called_unguarded(f, r) do
      root(f, r)
      call_edge(h, f)
      not call_instr(func: h, callee: f)
      not handed(func: h, callee: f)
    end

    relation callers_take(func: func_id, raise: symbol)

    rule callers_take(f, r) do
      root(f, r)
      call_edge(callee: f)
      not called_unguarded(f, r)
    end

    # ── The answer ──

    rule escapes_through(site: s, func: f, raise: r, first: {:at, s}) do
      asked(site: s, site_func: f, func: f, raise: r)
      not site_takes(s, f, r)
      not callers_take(f, r)
    end

    rule escapes_through(site: s, func: f, raise: r, first: first) do
      asked(site: s, site_func: g, func: f, raise: r)
      reaches(root: f, raise: r, callee: g, first: first)
      not site_takes(s, g, r)
      not callers_take(f, r)
    end

    rule escapes(s, f, r), do: escapes_through(site: s, func: f, raise: r)

    rule rescued(s, f, r) do
      asked(site: s, func: f, raise: r)
      not escapes(s, f, r)
    end
  end
end
