defmodule Argus.Findings.Anchor do
  @moduledoc """
  Where a finding points: an anchor made from the IDs a row carries.

  The facts spell locations as strings — an instruction ID
  (`"Mod:fun/2#7"`), a function ID (`"Mod:fun/2"`), a module as
  `inspect/1` prints it (`"MyApp.Cache"`, `":lists"`) — and a column that
  could not be resolved says `"dynamic"`. A column that holds an
  instruction or none is a value that says which (`t:where/0`), and is
  matched, not parsed. An anchor is the most precise of these a row
  allows, with the coarser fields filled in from it:

  - `instr` — an `Argus.InstrId` when the row carries an instruction ID.
  - `mfa` — `{module, function, arity}` when the row carries a function
    ID (or names a well-known callback such as `init/1`).
  - `module` — set whenever the row names a module at all.

  An instruction ID is opaque: where it is comes from the table of the
  build the builder runs in (`Argus.Findings.Scope`, `Argus.Sites`), not
  from its text. A function ID is still read as it is spelled
  (`Argus.InstrId.parse_func/1`): a function may be one the program only
  calls, which no table of the program's instructions holds.

  Anchoring is best-effort by design: an ID the table does not hold, or
  a function ID that does not parse, yields an empty anchor (or the next
  coarser one, for `at_site/2` and `at_site_in_func/3`), never an error.
  Analysis modules reach these through `Argus.Findings`' delegates
  (`Findings.at_site/2`, ...), so one alias serves a finding builder.

  ## Atom creation

  Anchoring converts module and function name strings back to atoms with
  `String.to_atom/1`. Those names come from BEAM files the caller asked
  Argus to disassemble, so the atoms already exist in this node's atom
  table — anchoring does not grow it. Do not feed findings from untrusted
  `.beam` files into a long-lived node; run Argus in a sandbox process
  instead (this is how lowdown consumes uploads).
  """

  alias Argus.Findings.Scope
  alias Argus.InstrId
  alias Argus.Sites

  @typedoc "Code location attached to a finding, most precise field wins."
  @type t :: %{
          module: module() | nil,
          mfa: mfa() | nil,
          instr: InstrId.t() | nil
        }

  @doc "The anchor that points nowhere."
  @spec empty() :: t()
  def empty, do: %{module: nil, mfa: nil, instr: nil}

  @doc """
  Anchor for an instruction ID, looked up in the table of the build in
  scope (`Argus.Findings.Scope`).

  Anything the table does not hold (a `"dynamic"` placeholder, free-form
  text) yields an empty anchor rather than an error — anchors are
  best-effort by design.
  """
  @spec at_instr(String.t()) :: t()
  def at_instr(id) when is_binary(id), do: anchored(Scope.fetch(id))

  @doc """
  Anchor for an instruction ID, looked up in `sites`.

      iex> sites = Argus.Sites.of_table(Argus.Sites.table(Demo, [{:run, 1, 3}]))
      iex> Argus.Findings.Anchor.at_instr(sites, "Demo:run/1#2").mfa
      {Demo, :run, 1}
      iex> Argus.Findings.Anchor.at_instr(sites, "Demo:run/1#7")
      %{module: nil, mfa: nil, instr: nil}
  """
  @spec at_instr(Sites.t(), String.t()) :: t()
  def at_instr(%Sites{} = sites, id) when is_binary(id), do: anchored(Sites.fetch(sites, id))

  defp anchored({:ok, %InstrId{} = instr}) do
    anchor = at_parts(instr.module, instr.func, instr.arity)
    %{anchor | instr: instr}
  end

  defp anchored(:error), do: empty()

  @typedoc """
  A column that holds an instruction or none (the facts' `where`,
  `Argus.Schema.Types`): `{:at, id}`, `{:nowhere}` where there is none to
  point at, `{:somewhere}` where there is one the bytecode did not show.
  """
  @type where :: {:at, String.t()} | {:nowhere} | {:somewhere}

  @doc """
  Anchor for a `where`: the instruction's, and the empty anchor for
  none.

      iex> Argus.Findings.Anchor.at_where({:at, "M:f/1#3"}).instr.idx
      3

      iex> Argus.Findings.Anchor.at_where({:nowhere})
      %{module: nil, mfa: nil, instr: nil}
  """
  @spec at_where(where()) :: t()
  def at_where({:at, id}) when is_binary(id), do: at_instr(id)
  def at_where({:nowhere}), do: empty()
  def at_where({:somewhere}), do: empty()

  @typedoc """
  What closes a span (the facts' `span_end`, `Argus.Schema.Types`): the
  handler's last instruction, nothing, or a wrapper function.
  """
  @type span_end :: {:ends_at, String.t()} | {:unended} | {:wrapper, String.t()}

  @doc """
  Anchor for the end of a span: the instruction's where it ends at one,
  and the empty anchor where it has none (a wrapper is a function the
  finding names, and closes no span).

      iex> Argus.Findings.Anchor.at_end({:ends_at, "M:f/1#3"}).instr.idx
      3

      iex> Argus.Findings.Anchor.at_end({:wrapper, "M:f/1"})
      %{module: nil, mfa: nil, instr: nil}
  """
  @spec at_end(span_end()) :: t()
  def at_end({:ends_at, id}) when is_binary(id), do: at_instr(id)
  def at_end({:unended}), do: empty()
  def at_end({:wrapper, func}) when is_binary(func), do: empty()

  @doc "Anchor for a function ID string (`\"Mod:func/arity\"`)."
  @spec at_func(String.t()) :: t()
  def at_func(func_id) when is_binary(func_id) do
    case InstrId.parse_func(func_id) do
      {:ok, %{module: module, func: func, arity: arity}} -> at_parts(module, func, arity)
      :error -> empty()
    end
  end

  @doc """
  Anchor for a known callback on a module string.

  Several relations report a module known to implement a specific callback
  (`init/1`, `handle_cast/2`, ...) without carrying a function ID — this
  reconstructs the precise anchor.
  """
  @spec at_mfa(String.t(), atom(), arity()) :: t()
  def at_mfa(module_string, func, arity)
      when is_binary(module_string) and is_atom(func) and is_integer(arity) do
    case module_atom(module_string) do
      nil -> empty()
      module -> %{module: module, mfa: {module, func, arity}, instr: nil}
    end
  end

  @doc ~S|Anchor for a module string (`"MyApp.Cache"` or `":lists"`).|
  @spec at_module(String.t()) :: t()
  def at_module(module_string) when is_binary(module_string) do
    %{module: module_atom(module_string), mfa: nil, instr: nil}
  end

  @doc """
  Anchor for a site ID of either precision, falling back to a module.

  Witness columns hold an instruction ID where the extractor had one and
  a function ID otherwise; extractors mark sites they cannot resolve
  with a `"dynamic"` placeholder. This tries the most precise parse
  first — instruction, then function, then the module fallback — so a
  finding never loses its module anchor to an unresolvable site.

  The second argument is a module string (`"MyApp.Cache"`, `":lists"`).
  When the row names the function the site is in, use
  `at_site_in_func/3`, which falls back to that function instead.

  A column typed `where` says which it holds, and nothing is tried: an
  instruction anchors there (at the module, when the table does not hold
  it), and none anchors at the module.

      iex> Argus.Findings.Anchor.at_site({:nowhere}, "M")
      %{module: M, mfa: nil, instr: nil}

  A column that holds an instruction or the function a row is about (a
  `code_place`) anchors at whichever it holds.

      iex> Argus.Findings.Anchor.at_site({:function, "M:f/1"}, "M").mfa
      {M, :f, 1}
  """
  @spec at_site(String.t() | where() | {:function, String.t()}, String.t()) :: t()
  def at_site(id, module_string)
      when is_binary(id) and is_binary(module_string) do
    with %{instr: nil} <- at_instr(id),
         %{mfa: nil} <- at_func(id) do
      at_module(module_string)
    end
  end

  def at_site({:at, id}, module_string) when is_binary(id) and is_binary(module_string) do
    with %{instr: nil} <- at_instr(id), do: at_module(module_string)
  end

  def at_site({:function, func_id}, module_string)
      when is_binary(func_id) and is_binary(module_string) do
    with %{mfa: nil} <- at_func(func_id), do: at_module(module_string)
  end

  def at_site({:nowhere}, module_string) when is_binary(module_string),
    do: at_module(module_string)

  def at_site({:somewhere}, module_string) when is_binary(module_string),
    do: at_module(module_string)

  @doc """
  Anchor for a site ID inside a known function, falling back to that
  function.

  Like `at_site/2`, but the fallback is a function ID
  (`"Mod:fun/arity"`) rather than a module string: a row whose site is
  empty or `"dynamic"` still anchors at the function it names. When the
  function ID does not parse either, `module_string` (when given) is the
  last resort.

      iex> Argus.Findings.Anchor.at_site_in_func("M:f/1#3", "M:f/1").instr.idx
      3

      iex> Argus.Findings.Anchor.at_site_in_func("dynamic", ":lists:map/2").mfa
      {:lists, :map, 2}

      iex> Argus.Findings.Anchor.at_site_in_func("", "dynamic", "M").module
      M

  A column typed `where` says which it holds: an instruction anchors
  there, and none (or an instruction the table does not hold) at the
  function.

      iex> Argus.Findings.Anchor.at_site_in_func({:nowhere}, ":lists:map/2").mfa
      {:lists, :map, 2}

      iex> Argus.Findings.Anchor.at_site_in_func({:at, "M:f/1#3"}, "M:f/1").instr.idx
      3
  """
  @spec at_site_in_func(String.t() | where(), String.t(), String.t() | nil) :: t()
  def at_site_in_func(site, func_id, module_string \\ nil)

  def at_site_in_func(site, func_id, module_string)
      when is_binary(site) and is_binary(func_id) and
             (is_nil(module_string) or is_binary(module_string)) do
    with %{instr: nil} <- at_instr(site),
         %{mfa: nil} <- at_func(site),
         %{mfa: nil} <- at_func(func_id) do
      if module_string, do: at_module(module_string), else: empty()
    end
  end

  def at_site_in_func({:at, site}, func_id, module_string)
      when is_binary(site) and is_binary(func_id) and
             (is_nil(module_string) or is_binary(module_string)) do
    with %{instr: nil} <- at_instr(site), do: in_func(func_id, module_string)
  end

  def at_site_in_func(none, func_id, module_string)
      when none in [{:nowhere}, {:somewhere}] and is_binary(func_id) and
             (is_nil(module_string) or is_binary(module_string)),
      do: in_func(func_id, module_string)

  defp in_func(func_id, module_string) do
    with %{mfa: nil} <- at_func(func_id) do
      if module_string, do: at_module(module_string), else: empty()
    end
  end

  @doc """
  The anchor of the first value in a row that is an instruction's ID or
  reads as a function's, or the empty anchor. The generic rendering of a row
  (a relation with no builder, or a row its builder raised on) anchors
  here.

      iex> Argus.Findings.Anchor.from_row(["dynamic", "M:f/1", "M:g/2#4"]).mfa
      {M, :f, 1}

      iex> Argus.Findings.Anchor.from_row(["dynamic", "error"])
      %{module: nil, mfa: nil, instr: nil}
  """
  @spec from_row(Argus.Analysis.row()) :: t()
  def from_row(row) when is_list(row) do
    Enum.find_value(row, empty(), fn value ->
      case from_value(value) do
        %{instr: nil} -> from_func(value)
        anchor -> anchor
      end
    end)
  end

  defp from_func(value) when is_binary(value) do
    with %{mfa: nil} <- at_func(value), do: nil
  end

  defp from_func({:wrapper, func}) when is_binary(func), do: from_func(func)
  defp from_func({:function, func}) when is_binary(func), do: from_func(func)
  defp from_func(_value), do: nil

  # A column's anchor as an instruction: text that is an instruction's
  # ID, a `where` that holds one, and nothing for any other value.
  defp from_value(value) when is_binary(value), do: at_instr(value)
  defp from_value({:at, id}) when is_binary(id), do: at_instr(id)
  defp from_value({:ends_at, id}) when is_binary(id), do: at_instr(id)
  defp from_value(_value), do: empty()

  @doc """
  Converts an `inspect/1`-rendered module string back to the module atom.

  Returns `nil` for the `"dynamic"` placeholder and anything else that
  isn't a module rendering — a function ID (`"Foo.Bar:baz/1"`,
  `":lists:map/2"`) included, so a builder that passes one where a
  module belongs gets no anchor rather than an invented module. An
  Erlang module whose name contains `:` or `/` cannot be told from a
  function ID and reads as `nil` too.

      iex> Argus.Findings.Anchor.module_atom("Foo.Bar")
      Foo.Bar

      iex> Argus.Findings.Anchor.module_atom(":lists")
      :lists

      iex> Argus.Findings.Anchor.module_atom("Foo.Bar:baz/1")
      nil
  """
  @spec module_atom(String.t()) :: module() | nil
  def module_atom("dynamic"), do: nil
  def module_atom(""), do: nil
  def module_atom(":"), do: nil

  def module_atom(":" <> erlang_name) do
    name = strip_quotes(erlang_name)

    if name == "" or String.contains?(name, [":", "/"]),
      do: nil,
      else: String.to_atom(name)
  end

  # What `inspect/1` prints for an Elixir module: dot-separated segments,
  # each an uppercase letter then word characters. Anything else it
  # quotes (`:"Elixir.Foo.bar"`), and that goes through the Erlang branch.
  def module_atom(alias_string) do
    if String.match?(alias_string, ~r/^[A-Z][A-Za-z0-9_]*(\.[A-Z][A-Za-z0-9_]*)*$/),
      do: Module.concat([alias_string]),
      else: nil
  end

  defp at_parts(module_string, func, arity) do
    case module_atom(module_string) do
      nil -> empty()
      module -> %{module: module, mfa: {module, String.to_atom(func), arity}, instr: nil}
    end
  end

  # Quoted Erlang atoms render as :"foo bar" — strip the quotes.
  defp strip_quotes(name) do
    case name do
      <<?", inner::binary>> -> String.trim_trailing(inner, "\"")
      _ -> name
    end
  end
end
