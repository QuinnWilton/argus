defmodule Argus.Test.Morph do
  @moduledoc """
  Transformations of Elixir source, text to text, that a metamorphic
  test applies before it asks argus again (`Argus.Test.Metamorphic`).

  Each takes any source that parses and gives source that means the
  same program, up to the renaming it says it performs: a result that
  no longer compiles, or compiles with a warning the original did not
  have, is the transformation's fault, and `Argus.Test.Metamorphic`
  reports it as such rather than as a finding that moved.

  Some keep what argus reports by design (a renaming, another order of
  the functions, code nothing calls, no debug information, a private
  helper's parameters swapped). Others change the code's shape in ways
  an analysis may or may not see through (a call moved into a helper,
  the Erlang compiler's inlining): a relation over one of those is held
  with a list of named exceptions.

  A transformed source is printed by `Macro.to_string/1`, so its lines
  are not the original's: a comparison across a transformation is by
  a finding's kind and function, never its line.
  """

  @typedoc "Elixir source text holding one or more modules."
  @type source :: String.t()

  @typedoc "The order `reorder/2` gives a module's functions."
  @type order :: :reverse | {:shuffle, integer()}

  @private_prefix "zz_"
  @dead_public :morph_dead
  @dead_private :morph_dead_step
  @helper_prefix "morph_call_"

  @doc "What `rename_private/1` puts before a private function's name."
  @spec private_prefix() :: String.t()
  def private_prefix, do: @private_prefix

  @doc "The functions `dead_code/1` adds to a module."
  @spec dead_functions() :: [atom()]
  def dead_functions, do: [@dead_public, @dead_private]

  @doc "What the name of a helper `extract_calls/1` adds starts with."
  @spec helper_prefix() :: String.t()
  def helper_prefix, do: @helper_prefix

  @doc """
  Every module under `from` named under `to` instead. Textual, so an
  alias, a quoted atom and a string that spell the name move with it.
  """
  @spec rename(source(), String.t(), String.t()) :: source()
  def rename(source, from, to), do: String.replace(source, from, to)

  @doc """
  Each private function given another name (`private_prefix/0` before
  it), at its clauses, its calls and its captures. A name a public
  function or a macro of the module also has is kept: a private
  function's name is no part of any API, and a public one's may be.
  """
  @spec rename_private(source()) :: source()
  def rename_private(source) do
    transform_modules(source, fn body ->
      names = private_names(body)

      if MapSet.size(names) == 0 do
        body
      else
        within_module(body, fn
          {:&, meta, [{:/, slash, [{name, name_meta, context}, arity]}]} = node
          when is_atom(name) and is_atom(context) ->
            if MapSet.member?(names, name),
              do: {:&, meta, [{:/, slash, [{renamed(name), name_meta, context}, arity]}]},
              else: node

          # A definition with no parameter list is spelled as a variable is.
          {:defp, meta, [{name, name_meta, context} | rest]} = node
          when is_atom(name) and is_atom(context) ->
            if MapSet.member?(names, name),
              do: {:defp, meta, [{renamed(name), name_meta, context} | rest]},
              else: node

          {name, meta, args} = node when is_atom(name) and is_list(args) ->
            if MapSet.member?(names, name), do: {renamed(name), meta, args}, else: node

          node ->
            node
        end)
      end
    end)
  end

  defp renamed(name), do: String.to_atom(@private_prefix <> Atom.to_string(name))

  @doc """
  An exported function nothing calls, and a private one only it calls,
  added to each module that defines a function (`dead_functions/0`).
  """
  @spec dead_code(source()) :: source()
  def dead_code(source) do
    transform_modules(source, fn body ->
      if Enum.any?(body, &def?/1) do
        body ++
          [
            quote do
              def unquote(@dead_public)(a, b),
                do: unquote(@dead_private)({a, b}, [a | List.wrap(b)])
            end,
            quote do
              defp unquote(@dead_private)(x, y), do: Enum.map(y, fn e -> {e, x} end)
            end
          ]
      else
        body
      end
    end)
  end

  @doc """
  Each module compiled without debug information
  (`@compile {:debug_info, false}`): argus reads bytecode, so what it
  reports of a module does not depend on the chunk.
  """
  @spec no_debug_info(source()) :: source()
  def no_debug_info(source), do: compile_with(source, {:debug_info, false})

  @doc """
  Each module compiled with the Erlang compiler's `inline`: a small
  local function's body is copied into its callers. The program means
  the same; what an analysis sees of it does not stay the same, since
  a finding that named the helper now names its caller, and a kind
  that says how far away a thing happens says it is nearer.
  """
  @spec inline(source()) :: source()
  def inline(source), do: compile_with(source, :inline)

  defp compile_with(source, option) do
    transform_modules(source, fn body ->
      if Enum.any?(body, &def?/1),
        do: [quote(do: @compile(unquote(option))) | body],
        else: body
    end)
  end

  @doc """
  A module's functions in another order: the forms before the first
  function stay where they are, and what follows is cut into one piece
  per function (the attributes written above it, then its clauses), and
  the pieces put in `order`.
  """
  @spec reorder(source(), order()) :: source()
  def reorder(source, order \\ :reverse) do
    transform_modules(source, fn body ->
      {prelude, rest} = Enum.split_while(body, &(not def?(&1) and not attribute_of_def?(&1)))
      prelude ++ (rest |> pieces() |> ordered(order) |> List.flatten())
    end)
  end

  defp ordered(pieces, :reverse), do: Enum.reverse(pieces)

  defp ordered(pieces, {:shuffle, seed}) when is_integer(seed) do
    # A permutation that is a function of the seed and the pieces alone,
    # so a failure's knobs give the same source again.
    pieces
    |> Enum.with_index()
    |> Enum.sort_by(fn {_piece, index} -> :erlang.phash2({seed, index}) end)
    |> Enum.map(&elem(&1, 0))
  end

  @doc """
  The two parameters of each private two-argument function swapped, at
  its clauses and at each call of it. A function that is captured by
  name (`&name/2`), that has a default argument, or whose name a public
  function or a macro of the module also has, is left as it is.

  A rule that reads an argument by its position (its register) and not
  by what flows into it answers differently for the swapped module.
  """
  @spec flip_params(source()) :: source()
  def flip_params(source) do
    transform_modules(source, fn body ->
      names = flippable(body)

      if MapSet.size(names) == 0 do
        body
      else
        body
        # A pipe supplies its right side's first argument: written out
        # first, so the swap sees every call with its two arguments.
        |> within_module(fn
          {:|>, _, [left, {name, meta, args}]} = node when is_atom(name) and is_list(args) ->
            if MapSet.member?(names, name), do: {name, meta, [left | args]}, else: node

          node ->
            node
        end)
        |> within_module(fn
          {name, meta, [a, b]} = node when is_atom(name) ->
            if MapSet.member?(names, name), do: {name, meta, [b, a]}, else: node

          node ->
            node
        end)
      end
    end)
  end

  defp flippable(body) do
    {_, seen} =
      walk_module(body, %{flip: MapSet.new(), keep: MapSet.new()}, fn
        {:defp, _, [head | _]} = node, acc ->
          case head_of(head) do
            {name, [a, b]} ->
              acc = if default?(a) or default?(b), do: keep(acc, name), else: acc
              {node, %{acc | flip: MapSet.put(acc.flip, name)}}

            _other ->
              {node, acc}
          end

        {:&, _, [{:/, _, [{name, _, context}, 2]}]} = node, acc
        when is_atom(name) and is_atom(context) ->
          {node, keep(acc, name)}

        {kind, _, [head | _]} = node, acc when kind in [:def, :defmacro, :defmacrop] ->
          case head_of(head) do
            # The swap tells calls apart by name and two arguments, so a
            # public function of the name keeps the name out whatever
            # its arity: its callers out of view are not rewritten.
            {name, _args} -> {node, keep(acc, name)}
            nil -> {node, acc}
          end

        node, acc ->
          {node, acc}
      end)

    MapSet.difference(seen.flip, seen.keep)
  end

  defp keep(acc, name), do: %{acc | keep: MapSet.put(acc.keep, name)}

  defp default?({:\\, _, _}), do: true
  defp default?(_), do: false

  @doc """
  Each call of another module's function, in the body of a function,
  moved into a private helper of its own that makes the call
  (`helper_prefix/0` and a number). The arguments are evaluated where
  the call was, in the same order.

  The helpers are not all one shape, since a person's are not. By the
  helper's number, in turn: one that takes the call's arguments as they
  stand; one that keeps the call's constant arguments to itself and
  takes the rest; one that takes the arguments in the opposite order;
  and one that hands its arguments to a second helper, which makes the
  call. With `shape`, every helper is of the one shape named.

  Left where it is: a call in a guard, a pattern or a capture, a call
  of a macro this cannot move (one whose module the source `require`s
  or `import`s, or `Kernel`'s), and a call inside a closure or a
  `quote`.

  With `which`, only the calls it answers true for are moved: it is
  told the call's module as written (`":ets"`, `"GenServer"`), its
  function and its arity. That is how the one call whose place a
  verdict turns on is found.
  """
  @type helper_shape :: :plain | :keeps_constants | :reversed | :chained
  @spec extract_calls(
          source(),
          ({String.t(), atom(), arity()} -> boolean()),
          helper_shape() | :each
        ) :: source()
  def extract_calls(source, which \\ fn _call -> true end, shape \\ :each) do
    transform_modules(source, fn body ->
      skip = macro_modules(body)

      {body, helpers} =
        Enum.map_reduce(body, [], fn
          {kind, meta, [head, clauses]}, helpers
          when kind in [:def, :defp] and is_list(clauses) ->
            {clauses, helpers} =
              Enum.map_reduce(clauses, helpers, fn {key, expr}, helpers ->
                {expr, helpers} = extract_from(expr, skip, which, shape, helpers)
                {{key, expr}, helpers}
              end)

            {{kind, meta, [head, clauses]}, helpers}

          form, helpers ->
            {form, helpers}
        end)

      body ++ Enum.reverse(helpers)
    end)
  end

  @helper_shapes [:plain, :keeps_constants, :reversed, :chained]

  # The remote calls of an expression replaced by calls of helpers, and
  # the helpers' definitions put before `helpers`.
  defp extract_from(expr, skip, which, shape, helpers) do
    Macro.traverse(
      expr,
      helpers,
      fn
        # Nothing under these is rewritten: a capture's and a quote's
        # contents are not calls made here, a closure's body runs in
        # another function, and a nested module is rewritten as itself.
        {form, _, _} = node, helpers when form in [:&, :quote, :fn, :defmodule] ->
          {kept(node), helpers}

        # A pipe supplies its right side's first argument: written out,
        # so the helper is handed every argument of the call.
        {:|>, _, [left, {{:., _, [_target, function]} = dot, meta, args}]}, helpers
        when is_atom(function) and is_list(args) ->
          {{dot, meta, [left | args]}, helpers}

        # A clause's left side holds patterns and guards.
        {:->, meta, [left, right]}, helpers ->
          {{:->, meta, [kept(left), right]}, helpers}

        {op, meta, [left, right]}, helpers when op in [:=, :<-] ->
          {{op, meta, [kept(left), right]}, helpers}

        node, helpers ->
          {node, helpers}
      end,
      fn
        %{morph_kept: node}, helpers ->
          {node, helpers}

        {{:., _, [target, function]}, _, args} = call, helpers
        when is_atom(function) and is_list(args) ->
          if extractable?(target, skip) and
               which.({Macro.to_string(target), function, length(args)}) do
            number = length(helpers)

            shape =
              if shape == :each, do: Enum.at(@helper_shapes, rem(number, 4)), else: shape

            {site, added} = helper(shape, number, call, args)
            {site, added ++ helpers}
          else
            {call, helpers}
          end

        node, helpers ->
          {node, helpers}
      end
    )
  end

  # The call that stands where `call` stood and the helpers that make
  # it, the last defined first.
  defp helper(:plain, number, call, args) do
    name = helper_name(number)
    params = helper_params(length(args))
    {{name, [], args}, [define(name, params, put_elem(call, 2, params))]}
  end

  # The constants among the arguments stay written in the helper.
  defp helper(:keeps_constants, number, call, args) do
    name = helper_name(number)

    {inner, handed} =
      args
      |> Enum.with_index(1)
      |> Enum.map_reduce([], fn {arg, index}, handed ->
        if constant?(arg),
          do: {arg, handed},
          else: {Macro.var(:"arg#{index}", __MODULE__), [arg | handed]}
      end)

    params = Enum.reject(inner, &constant?/1)
    {{name, [], Enum.reverse(handed)}, [define(name, params, put_elem(call, 2, inner))]}
  end

  # The helper takes the arguments last first. They are still evaluated
  # first to last: each is bound where the call stood, in order.
  defp helper(:reversed, number, call, args) when length(args) > 1 do
    name = helper_name(number)
    params = helper_params(length(args))

    bound =
      for index <- 1..length(args), do: Macro.var(:"morph_#{number}_#{index}", __MODULE__)

    binds = for {var, arg} <- Enum.zip(bound, args), do: {:=, [], [var, arg]}
    site = {:__block__, [], binds ++ [{name, [], Enum.reverse(bound)}]}
    {site, [define(name, Enum.reverse(params), put_elem(call, 2, params))]}
  end

  defp helper(:reversed, number, call, args), do: helper(:plain, number, call, args)

  # A helper that hands its arguments to a second, which makes the call.
  defp helper(:chained, number, call, args) do
    name = helper_name(number)
    below = String.to_atom(Atom.to_string(name) <> "_below")
    params = helper_params(length(args))

    {{name, [], args},
     [define(below, params, put_elem(call, 2, params)), define(name, params, {below, [], params})]}
  end

  defp helper_name(number), do: String.to_atom(@helper_prefix <> Integer.to_string(number))

  defp helper_params(count),
    do: for(index <- 1..count//1, do: Macro.var(:"arg#{index}", __MODULE__))

  defp define(name, params, body) do
    quote do
      defp unquote(name)(unquote_splicing(params)) do
        unquote(body)
      end
    end
  end

  # An argument that is a constant as it is written.
  defp constant?(arg), do: is_atom(arg) or is_number(arg) or is_binary(arg)

  # A call's module is one this can move the call of: an Erlang module,
  # or an alias that is not known to hold macros the call may be.
  defp extractable?(target, _skip) when is_atom(target), do: true

  defp extractable?({:__aliases__, _, parts}, skip),
    do: not MapSet.member?(skip, List.last(parts)) and parts != [:Kernel]

  defp extractable?(_target, _skip), do: false

  # The last part of each module the body requires or imports, with the
  # modules whose calls are mostly macros.
  defp macro_modules(body) do
    {_, found} =
      walk_module(body, MapSet.new([:Logger, :Record, :Bitwise]), fn
        {form, _, [{:__aliases__, _, parts} | _]} = node, acc
        when form in [:require, :import] ->
          {node, MapSet.put(acc, List.last(parts))}

        node, acc ->
          {node, acc}
      end)

    found
  end

  @doc """
  The source of the module named `name` in `source`, for a failure to
  show: the `defmodule` whose full name is `name`, or nil when the
  source defines none.
  """
  @spec module_source(source(), String.t()) :: source() | nil
  def module_source(source, name) do
    case find_module(Code.string_to_quoted!(source), [], name) do
      nil -> nil
      ast -> Macro.to_string(ast)
    end
  end

  defp find_module({:defmodule, _, [{:__aliases__, _, parts}, [do: body]]} = node, outer, name) do
    full = outer ++ parts

    cond do
      Enum.map_join(full, ".", &Atom.to_string/1) == name -> node
      true -> find_module(body, full, name)
    end
  end

  defp find_module({:__block__, _, forms}, outer, name),
    do: Enum.find_value(forms, &find_module(&1, outer, name))

  defp find_module(forms, outer, name) when is_list(forms),
    do: Enum.find_value(forms, &find_module(&1, outer, name))

  defp find_module(_other, _outer, _name), do: nil

  # ── Walking ────────────────────────────────────────────────────────

  # A subtree a walk must leave as it is, held where `Macro.traverse/4`
  # sees a leaf; the walk's second function puts it back.
  defp kept(node), do: %{morph_kept: node}

  # `fun` applied to the list of forms of every `defmodule`'s body,
  # outer modules first, and the source printed again.
  defp transform_modules(source, fun) do
    source
    |> Code.string_to_quoted!()
    |> Macro.prewalk(fn
      {:defmodule, meta, [name, [do: body]]} ->
        {:defmodule, meta, [name, [do: {:__block__, [], fun.(forms(body))}]]}

      other ->
        other
    end)
    |> Macro.to_string()
  end

  defp forms({:__block__, _, forms}), do: forms
  defp forms(form), do: [form]

  # `fun` over every node of a module's forms, leaving the modules
  # nested in it as they are: a nested module's functions are its own.
  defp within_module(body, fun) do
    {body, :ok} = walk_module(body, :ok, fn node, :ok -> {fun.(node), :ok} end)
    body
  end

  defp walk_module(body, acc, fun) do
    {wrapped, acc} =
      Macro.traverse(
        body,
        acc,
        fn
          {:defmodule, _, _} = node, acc -> {kept(node), acc}
          node, acc -> fun.(node, acc)
        end,
        fn
          %{morph_kept: node}, acc -> {node, acc}
          node, acc -> {node, acc}
        end
      )

    {wrapped, acc}
  end

  # The names of a module's private functions that no public function
  # or macro of it shares.
  defp private_names(body) do
    {_, seen} =
      walk_module(body, %{private: MapSet.new(), public: MapSet.new()}, fn
        {kind, _, [head | _]} = node, acc when kind in [:def, :defp, :defmacro, :defmacrop] ->
          case {kind, head_of(head)} do
            {_, nil} -> {node, acc}
            {:defp, {name, _}} -> {node, %{acc | private: MapSet.put(acc.private, name)}}
            {_, {name, _}} -> {node, %{acc | public: MapSet.put(acc.public, name)}}
          end

        node, acc ->
          {node, acc}
      end)

    MapSet.difference(seen.private, seen.public)
  end

  # One piece per function: the forms written above it that are not
  # functions, then every clause of one name and arity.
  defp pieces(forms), do: pieces(forms, [], [])
  defp pieces([], [], acc), do: Enum.reverse(acc)
  defp pieces([], current, acc), do: Enum.reverse([Enum.reverse(current) | acc])

  defp pieces([form | rest], current, acc) do
    cond do
      def?(form) and current != [] and def?(hd(current)) and
          signature(hd(current)) != signature(form) ->
        pieces(rest, [form], [Enum.reverse(current) | acc])

      not def?(form) and current != [] and def?(hd(current)) ->
        pieces(rest, [form], [Enum.reverse(current) | acc])

      true ->
        pieces(rest, [form | current], acc)
    end
  end

  defp def?({kind, _, [_head | _]}) when kind in [:def, :defp], do: true
  defp def?(_), do: false

  defp attribute_of_def?({:@, _, [{name, _, _}]}) when name in [:impl, :doc, :spec], do: true
  defp attribute_of_def?(_), do: false

  defp signature({_kind, _, [head | _]}) do
    {name, args} = head_of(head)
    {name, length(args)}
  end

  # A definition's name and parameters, under its guard when it has one;
  # nil for a head that is not written out (an `unquote`).
  defp head_of({:when, _, [head | _]}), do: head_of(head)
  defp head_of({name, _, args}) when is_atom(name) and is_list(args), do: {name, args}
  defp head_of({name, _, context}) when is_atom(name) and is_atom(context), do: {name, []}
  defp head_of(_other), do: nil
end
