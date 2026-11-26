defmodule Argus.Rules.Analyses.Effects do
  @moduledoc """
  Check effects inside database transactions. External writes can survive rollback
  and repeat when a transaction is retried. External waits also hold the checked-out
  database connection for their duration, tying pool capacity to another service's
  latency.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Behaviours
  include Argus.Rules.Clientlib.RunsElsewhere
  include Argus.Rules.Clientlib.StagedProcesses
  include Argus.Rules.Clientlib.Tooling

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # ── Transaction call sites ───────────────────────────────────────

  @doc """
  Calls to transaction/1,2 on any Ecto.Repo implementation. Match the behaviour so
  application-specific repo names are covered.
  """
  relation transaction_site(id: instr_id, caller: func_id, repo: module_name)

  rule transaction_site(id, caller, repo) do
    remote_call(id: id, caller: caller, mod: repo, func: "transaction")
    behaves_as(repo, "Ecto.Repo")
  end

  # Repo.transact/2 and application wrappers run their function argument inside
  # Repo.transaction. Model that boundary because ordinary call traversal misses the
  # passed closure.
  rule transaction_site(id, caller, repo) do
    remote_call(id: id, caller: caller, mod: repo, func: "transact")
    behaves_as(repo, "Ecto.Repo")
  end

  # Postgrex and Ecto.Multi reach the same place by another route.
  rule transaction_site(id, caller, repo) do
    remote_call(id: id, caller: caller, mod: repo, func: "transaction")
    repo = "Postgrex"
  end

  # Transaction body
  #
  # Use the closure passed at the transaction site (`handed_closure`). Fall back to a
  # function's sole closure only when it is unambiguous. Multiple closures or
  # transactions on multiple repos prevent that fallback.

  relation transaction_body(site: instr_id, caller: func_id, repo: module_name, body: func_id)

  rule transaction_body(site: site, caller: caller, repo: repo, body: body) do
    transaction_site(site, caller, repo)
    fun_handed(id: site, caller: caller, callee: body)
    closure_def(caller, body)
  end

  rule transaction_body(site: site, caller: caller, repo: repo, body: body) do
    transaction_site(site, caller, repo)
    not fun_handed(id: site, caller: caller)
    sole_closure(caller, body)
    not transaction_on_another_repo(caller, repo)
  end

  # A transaction opened through a wrapper: the body is the closure the
  # wrapper's caller hands it, and the caller is the one that opens it.
  rule transaction_body(site: site, caller: caller, repo: repo, body: body) do
    transaction_wrapper(wrapper, k, repo)
    wrapper_call(site, caller, wrapper)
    fun_handed(id: site, caller: caller, callee: body, pos: k)
    closure_def(caller, body)
  end

  @doc """
  A function that hands its own parameter `param` on as a transaction's
  body: an application's wrapper of `transaction/1`, or a wrapper of
  one. The witness is the parameter standing where the body does, not
  the function's name.
  """
  relation transaction_wrapper(wrapper: func_id, param: number, repo: module_name)

  rule transaction_wrapper(wrapper, k, repo) do
    transaction_site(site, wrapper, repo)
    arg_param(id: site, param: k)
  end

  rule transaction_wrapper(outer, k, repo) do
    transaction_wrapper(wrapper, inner, repo)
    wrapper_call(site, outer, wrapper)
    arg_param(id: site, pos: inner, param: k)
  end

  @doc "A call of `callee` by `caller`, local or by its module's name."
  relation wrapper_call(id: instr_id, caller: func_id, callee: func_id)

  rule wrapper_call(id, caller, callee), do: local_call(id: id, caller: caller, target: callee)

  rule wrapper_call(id, caller, callee) do
    remote_call(id: id, caller: caller, mod: mod, func: name, arity: arity)
    function_def(func: callee, mod: mod, name: name, arity: arity)
  end

  relation transaction_on_another_repo(caller: func_id, repo: module_name)

  rule transaction_on_another_repo(caller, repo) do
    transaction_site(caller: caller, repo: repo)
    transaction_site(caller: caller, repo: other)
    other != repo
  end

  # ── Writes the database cannot undo ─────────────────────────────

  @doc """
  A transaction body or reachable function performs a write the database cannot undo.
  Include writes in detached processes, but count their process-table effects only at
  the start site (`runs_from_transaction`).
  """
  relation irreversible_write_in_transaction(
             opened: instr_id,
             caller: func_id,
             repo: module_name,
             category: symbol,
             api: symbol,
             via: func_id,
             site: instr_id
           )

  rule irreversible_write_in_transaction(
         opened: opened,
         caller: caller,
         repo: repo,
         category: category,
         api: api,
         via: via,
         site: site
       ) do
    transaction_body(site: opened, caller: caller, repo: repo, body: body)
    runs_in_transaction(body, via)
    irreversible_write(site: site, func: via, api: api, category: category)
  end

  rule irreversible_write_in_transaction(
         opened: opened,
         caller: caller,
         repo: repo,
         category: category,
         api: api,
         via: via,
         site: site
       ) do
    transaction_body(site: opened, caller: caller, repo: repo, body: body)
    runs_from_transaction(body, via)
    irreversible_write(site: site, func: via, api: api, category: category)
    not on_process_table(category)
  end

  @doc """
  A write outside the database's control, using the durable effect categories in
  `Argus.Rules.Clientlib.EffectModel`. Excludes logging and read-only effects such as
  configuration, dictionary, clock, or random reads.
  """
  relation irreversible_write(site: instr_id, func: func_id, api: symbol, category: symbol)

  rule irreversible_write(site: site, func: func, api: api, category: category) do
    impure_call(id: site, caller: func, api: api, category: category, mode: "write")
    durable_effect(category)
  end

  @doc """
  An effect of this category is on the process table: a message, a
  start, a name.
  """
  relation on_process_table(category: symbol)

  fact on_process_table("process")

  @doc """
  Transaction work includes the body, same-process callees, and tasks it awaits.
  Awaited external requests hold the transaction and connection until completion.
  """
  relation runs_in_transaction(body: func_id, via: func_id), inline: true

  rule runs_in_transaction(body, via), do: body_reach.reaches(body, via)

  # Forward from the transaction bodies only, and not into what a start runs in another
  # process, except a task a function the body reaches waits on (awaits_task,
  # Argus.Rules.Clientlib.StagedProcesses): the task its handle names, wherever it was started. A
  # task started and not waited on runs on its own; one started in a helper and awaited in the
  # body holds the transaction.
  instance body_reach = Forward[root: func_id]

  rule body_reach.edge(f, g) do
    call_edge(f, g)
    not starts_on(f, g)
  end

  rule body_reach.root(body, body), do: transaction_body(body: body)

  rule body_reach.edge(f, g) do
    awaits_task(func: f, runs: {:runs_function, g})
  end

  @doc """
  `caller` starts `fun` in a spawn, task, agent or forwarding helper. Functions merely
  registered or retained are traversed normally.
  """
  relation starts_on(caller: func_id, fun: func_id)

  rule starts_on(caller, fun) do
    runs_elsewhere(caller, fun)
    process_start(func: caller, kind: kind, runs: runs)
    kind != "server"
    runs = {:runs_function, fun}
  end

  rule starts_on(caller, fun) do
    runs_elsewhere(caller, fun)
    fun_handed_to(caller, fun, sink)
    fun_sink(sink, "start")
  end

  @doc """
  Functions run by the transaction body, including detached processes and registered
  funs. External writes still count after detachment. Process-table effects in detached
  work are covered by the start finding and are not reported again. Call-graph reach
  alone does not establish when a stored fun runs.
  """
  relation runs_from_transaction(body: func_id, via: func_id), inline: true

  rule runs_from_transaction(body, via), do: started_reach.reaches(body, via)

  instance started_reach = Forward[root: func_id], edge: call_edge

  rule started_reach.root(body, body), do: transaction_body(body: body)

  # ── Findings ─────────────────────────────────────────────────────

  @doc """
  An effect a transaction body performs that a rollback cannot undo. `context` is
  always `transaction` and `scope` names the repo; the columns keep the relation's
  earlier shape. `via` performs the effect, `site` anchors it, and `opened` identifies
  the transaction call.
  """
  relation effect_in_context(
             func: func_id,
             context: symbol,
             scope: module_name,
             category: symbol,
             api: symbol,
             via: func_id,
             site: instr_id,
             opened: instr_id
           )

  output effect_in_context

  # Match each transaction body to the repo at its own call site, avoiding unrelated
  # repos used by the same caller.
  rule effect_in_context(
         func: caller,
         context: "transaction",
         scope: repo,
         category: category,
         api: api,
         via: via,
         site: site,
         opened: opened
       ) do
    irreversible_write_in_transaction(
      opened: opened,
      caller: caller,
      repo: repo,
      category: category,
      api: api,
      via: via,
      site: site
    )
  end
end
