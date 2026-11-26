defmodule Argus.Rules.Clientlib.Answers do
  @moduledoc """
  Resolve call-result origins through wrappers. `answers_call` requires every returning
  path to forward a call result, its immediate payload, or that payload rewrapped.
  Follow wrappers to external APIs; unrelated returns or deeper payloads make the
  result opaque. This proves all origins, unlike points-to's possible origins.
  Seed `answer_demand(site, func)`. Read `call_origin(site, origin, depth)` and
  `call_opaque(site)`; depth is 0 or 1, including any payload extraction by the
  consumer. Nested already_started pids are excluded.
  Requires `Argus.Rules.Clientlib.Imports` for `call_instr` and the Layer-2 `answers_call`
  relation.
  """

  use Herbrand.Rules

  @doc """
  Follow only return wrappers needed by a requested call. Keep every return path,
  including paths deeper than the payload bound: they can make an answer opaque.
  """
  relation answer_demand(site: instr_id, func: func_id), inline: true

  rule wrapper_answer_asked(g) do
    answer_demand(c, f)
    call_instr(f, g, c)
  end

  rule wrapper_answer_asked(h) do
    wrapper_answer_asked(g)
    answers_call(func: g, site: d)
    call_instr(g, h, d)
  end

  @doc """
  One of the calls outside the program (a library's, a BIF) whose
  answer `func` may hand back, `depth` payloads down, through the
  program's wrappers.
  """
  relation wrapper_answer(func: func_id, origin: instr_id, depth: number),
    private: true,
    demand: [:func]

  rule wrapper_answer(g, d, k) do
    answers_call(g, d, k)
    not call_instr(func: g, id: d)
  end

  rule wrapper_answer(g, o, k + j) do
    answers_call(g, d, k)
    call_instr(g, h, d)
    wrapper_answer(h, o, j)
    k + j <= 1
  end

  @doc """
  A returned call has no traceable origin because its callee has no known answer or the
  relevant payload exceeds the depth bound.
  """
  relation answer_opaque(func: func_id), private: true, demand: [:func]

  # `answer_opaque` is asked for wherever `wrapper_answer` is.
  rule answer_opaque_asked(func), do: wrapper_answer_asked(func)

  rule answer_opaque(g) do
    answers_call(func: g, site: d)
    call_instr(g, h, d)
    not answers_call(func: h)
  end

  rule answer_opaque(g) do
    answers_call(func: g, site: d)
    call_instr(g, h, d)
    answer_opaque(h)
  end

  rule answer_opaque(g) do
    answers_call(g, d, k)
    call_instr(g, h, d)
    wrapper_answer(func: h, depth: j)
    k + j > 1
  end

  @doc """
  The call at site may return origin's result at payload depth depth. External calls
  are their own origins; project calls inherit callee origins.
  """
  relation call_origin(site: instr_id, origin: instr_id, depth: number)

  rule call_origin(c, c, 0) do
    answer_demand(c, f)
    not call_instr(func: f, id: c)
  end

  rule call_origin(c, o, j) do
    answer_demand(c, f)
    call_instr(f, g, c)
    wrapper_answer(g, o, j)
  end

  @doc """
  A call whose answers are not all known: to a function of the program
  that answers nothing, or an opaque one.
  """
  relation call_opaque(site: instr_id)

  rule call_opaque(c) do
    answer_demand(c, f)
    call_instr(f, g, c)
    not answers_call(func: g)
  end

  rule call_opaque(c) do
    answer_demand(c, f)
    call_instr(f, g, c)
    answer_opaque(g)
  end
end
