defmodule Herbrand.Test.GenerateFloats do
  @moduledoc """
  A generator of small programs over floats, with their inputs, for
  properties of the reference engine alone: how it holds a float, at
  the top of a row and inside a union value or a list.

  The declarations are fixed: two float inputs (`f32` and `f64`), an
  input of a union whose constructors hold a float of each width, and an
  input of lists of `f32`. A program is those and a choice of rules from
  a fixed menu, each with an output of its own, so a failing program
  shrinks toward one rule.

  ## What it covers

  Floats joined between a scalar column and a field of a union value or
  an element of a list; arithmetic that underflows to zero from either
  side, that overflows to an infinity and that has no number; arithmetic
  over constants alone; comparisons; `to_string` and `trunc`; values
  built with a computed float; a `min` lattice over floats; a recursion
  that halves a float until it is small; aggregates over floats, a
  `sum` and a `mean` at either width and of an expression among them;
  a float power.

  The inputs' floats are given as a host may spell them: either zero,
  an `f64` where the column is an `f32`, the infinities and the NaN.

  ## What it does not

  FlowLog: an engine's floats are its platform's, and these programs
  are held to the definition only.
  """

  alias Herbrand.IR
  alias Herbrand.Reference.Value

  @type generated :: %{
          program: IR.Program.t(),
          inputs: Herbrand.Reference.rows(),
          types: %{String.t() => [Herbrand.Reference.Plan.type()]}
        }

  # The edges first: both zeros, values whose products underflow from
  # either side, an `f64` that is no `f32`, the greatest `f32`.
  @floats [
    0.0,
    -0.0,
    1.0,
    -1.5,
    0.1,
    1.0e-30,
    -1.0e-30,
    3.0e38,
    2.5,
    :infinity,
    :neg_infinity,
    :nan
  ]

  defp var(name), do: %IR.Var{name: name}
  defp float(text), do: %IR.Float{text: text}
  defp atom(relation, args), do: %IR.Atom{relation: relation, args: args}
  defp term(constructor, args), do: %IR.Construct{constructor: constructor, args: args}
  defp op(op, left, right), do: %IR.BinOp{op: op, left: left, right: right}
  defp test(op, left, right), do: %IR.Compare{op: op, left: left, right: right}
  defp call(name, args), do: %IR.Call{name: name, args: args}

  # An aggregate of a target over every row of a relation of one column.
  defp aggregate(op, target, relation),
    do: %IR.Aggregate{op: op, target: target, body: [atom(relation, [var("u")])]}

  defp declarations do
    [
      %IR.TypeDecl{
        name: "reading",
        kind: :alias,
        type: {:union, [{"at", [{"x", :f32}]}, {"wide", [{"y", :f64}]}, {"none", []}]}
      },
      %IR.TypeDecl{name: "floats", kind: :alias, type: {:list, :f32, nil}},
      input("a", x: :f32),
      input("w", y: :f64),
      input("given", r: {:named, "reading"}),
      input("listed", l: {:named, "floats"})
    ]
    |> List.flatten()
  end

  defp input(name, fields) do
    [
      %IR.Relation{name: name, fields: fields(fields), mode: :mutable},
      %IR.Input{relation: name}
    ]
  end

  defp fields(fields),
    do: for({name, type} <- fields, do: %IR.Field{name: Atom.to_string(name), type: type})

  # The menu: an output's name, its columns, and its rules.
  defp menu do
    reading = {:named, "reading"}

    [
      {"xs", [x: :f32], [{[var("x")], [atom("given", [term("at", [var("x")])])]}]},
      {"both", [x: :f32],
       [{[var("x")], [atom("given", [term("at", [var("x")])]), atom("a", [var("x")])]}]},
      {"wides", [y: :f64],
       [{[var("y")], [atom("given", [term("wide", [var("y")])]), atom("w", [var("y")])]}]},
      {"heads", [x: :f32],
       [
         {[var("x")],
          [
            atom("listed", [%IR.Cons{head: var("x"), tail: %IR.Wildcard{}}]),
            atom("a", [var("x")])
          ]}
       ]},
      {"tails", [l: {:named, "floats"}],
       [{[var("l")], [atom("listed", [%IR.Cons{head: %IR.Wildcard{}, tail: var("l")}])]}]},
      {"prod", [x: :f32],
       [{[op(:mul, var("u"), var("v"))], [atom("a", [var("u")]), atom("a", [var("v")])]}]},
      {"zeros", [x: :f32],
       [
         {[var("x")],
          [
            atom("a", [var("u")]),
            atom("a", [var("v")]),
            test(:eq, var("x"), op(:mul, var("u"), var("v"))),
            test(:eq, var("x"), float("0.0"))
          ]}
       ]},
      # `-u` as the rule modules write it: the zero is the float's only
      # once the checker has said so.
      {"neg", [x: :f32], [{[op(:sub, %IR.Int{value: 0}, var("u"))], [atom("a", [var("u")])]}]},
      {"wneg", [y: :f64],
       [
         {[var("y")],
          [atom("w", [var("u")]), test(:eq, var("y"), op(:sub, %IR.Int{value: 0}, var("u")))]}
       ]},
      {"wsum", [y: :f64],
       [{[op(:add, var("u"), var("v"))], [atom("w", [var("u")]), atom("w", [var("v")])]}]},
      {"quot", [y: :f64],
       [{[op(:div, var("u"), var("v"))], [atom("w", [var("u")]), atom("w", [var("v")])]}]},
      {"made", [r: reading],
       [{[term("at", [op(:mul, var("x"), float("0.5"))])], [atom("a", [var("x")])]}]},
      {"madew", [r: reading],
       [{[term("wide", [op(:div, var("y"), float("3.0"))])], [atom("w", [var("y")])]}]},
      {"same", [r: reading],
       [
         {[var("r")],
          [
            atom("given", [var("r")]),
            atom("a", [var("x")]),
            test(:eq, var("r"), term("at", [var("x")]))
          ]}
       ]},
      {"consed", [l: {:named, "floats"}],
       [
         {[%IR.Cons{head: op(:sub, var("x"), var("x")), tail: var("l")}],
          [atom("a", [var("x")]), atom("listed", [var("l")])]}
       ]},
      {"text", [s: :symbol], [{[call("to_string", [var("x")])], [atom("a", [var("x")])]}]},
      {"wtext", [s: :symbol], [{[call("to_string", [var("y")])], [atom("w", [var("y")])]}]},
      {"consts", [s: :symbol],
       [
         {[call("to_string", [op(:add, float("1.5"), float("2.5"))])],
          [
            atom("a", [%IR.Wildcard{}]),
            test(:lt, op(:mul, float("1.5"), float("2.0")), float("5.0"))
          ]}
       ]},
      {"whole", [n: :int32], [{[call("trunc", [var("x")])], [atom("a", [var("x")])]}]},
      {"small", [x: :f32],
       [
         {[var("x")],
          [atom("a", [var("x")]), test(:lt, var("x"), op(:add, float("0.5"), float("0.25")))]}
       ]},
      {"low", [k: :symbol, x: {:min, :f32}],
       [
         {[%IR.Str{value: "k"}, var("x")], [atom("a", [var("x")])]},
         {[%IR.Str{value: "k"}, var("x")], [atom("given", [term("at", [var("x")])])]}
       ]},
      {"halved", [x: :f32],
       [
         {[var("x")], [atom("a", [var("x")])]},
         {[op(:mul, var("x"), float("0.5"))],
          [atom("halved", [var("x")]), test(:gt, var("x"), float("1.0"))]}
       ]},
      {"least", [x: :f32],
       [
         {[var("x")],
          [
            test(:eq, var("x"), %IR.Aggregate{
              op: :min,
              target: var("u"),
              body: [atom("a", [var("u")])]
            })
          ]}
       ]},
      # A sum, a mean and a power of floats, at either width: a sum over
      # every row of a column, of the products of two, and in groups.
      {"total", [x: :f32], [{[var("x")], [test(:eq, var("x"), aggregate(:sum, var("u"), "a"))]}]},
      {"wtotal", [y: :f64],
       [
         {[var("y")],
          [
            test(:eq, var("y"), %IR.Aggregate{
              op: :sum,
              target: op(:mul, var("u"), var("v")),
              body: [atom("w", [var("u")]), atom("w", [var("v")])]
            })
          ]}
       ]},
      {"above", [y: :f64, t: :f64],
       [
         {[var("y"), var("t")],
          [
            atom("w", [var("y")]),
            test(:eq, var("t"), %IR.Aggregate{
              op: :sum,
              target: var("u"),
              body: [atom("w", [var("u")]), test(:gt, var("u"), var("y"))]
            })
          ]}
       ]},
      {"avg", [y: :f64], [{[var("y")], [test(:eq, var("y"), aggregate(:mean, var("u"), "a"))]}]},
      {"wavg", [x: :f32], [{[var("x")], [test(:eq, var("x"), aggregate(:mean, var("u"), "w"))]}]},
      {"navg", [y: :f64],
       [
         {[var("y")], [test(:eq, var("y"), aggregate(:mean, call("trunc", [var("u")]), "a"))]}
       ]},
      {"power", [y: :f64],
       [{[op(:pow, var("u"), var("v"))], [atom("w", [var("u")]), atom("w", [var("v")])]}]},
      {"root", [x: :f32], [{[op(:pow, var("u"), float("0.5"))], [atom("a", [var("u")])]}]},
      {"many", [n: :int32],
       [
         {[var("n")],
          [
            test(:eq, var("n"), %IR.Aggregate{
              op: :count,
              body: [atom("given", [term("at", [var("u")])]), atom("a", [var("u")])]
            })
          ]}
       ]}
    ]
  end

  @doc "The names of the menu's outputs."
  @spec outputs() :: [String.t()]
  def outputs, do: for({name, _fields, _rules} <- menu(), do: name)

  @doc "A generator of programs with their inputs and their outputs' column types."
  @spec program() :: StreamData.t(generated())
  def program do
    scalar = StreamData.member_of(@floats)

    value =
      StreamData.one_of([
        StreamData.map(scalar, &{:at, &1}),
        StreamData.map(scalar, &{:wide, &1}),
        StreamData.constant({:none})
      ])

    StreamData.fixed_map(%{
      chosen: StreamData.list_of(StreamData.member_of(outputs()), min_length: 1, max_length: 6),
      a: StreamData.list_of(scalar, max_length: 5),
      w: StreamData.list_of(scalar, max_length: 4),
      given: StreamData.list_of(value, max_length: 5),
      listed: StreamData.list_of(StreamData.list_of(scalar, max_length: 3), max_length: 4)
    })
    |> StreamData.map(fn made ->
      build(Enum.uniq(made.chosen), %{
        "a" => Enum.map(made.a, &[&1]),
        "w" => Enum.map(made.w, &[&1]),
        "given" => Enum.map(made.given, &[&1]),
        "listed" => Enum.map(made.listed, &[&1])
      })
    end)
  end

  @doc "The program of the menu's outputs named, over `inputs`."
  @spec build([String.t()], Herbrand.Reference.rows()) :: generated()
  def build(chosen, inputs) do
    picked = Enum.filter(menu(), fn {name, _fields, _rules} -> name in chosen end)

    statements =
      for {name, columns, rules} <- picked do
        [
          %IR.Relation{name: name, fields: fields(columns)},
          %IR.Output{relation: name}
          | for({head, body} <- rules, do: %IR.Rule{heads: [atom(name, head)], body: body})
        ]
      end

    %{
      program: %IR.Program{statements: declarations() ++ List.flatten(statements)},
      inputs: inputs,
      types: Map.new(picked, fn {name, columns, _rules} -> {name, Keyword.values(columns)} end)
    }
  end

  @doc """
  Inputs with every float as its column, field or element holds it: the
  spelling the engine is to read any other as.
  """
  @spec normal(Herbrand.Reference.rows()) :: Herbrand.Reference.rows()
  def normal(inputs) do
    %{
      "a" => for([x] <- inputs["a"], do: [Value.float(x, :f32)]),
      "w" => for([y] <- inputs["w"], do: [Value.float(y, :f64)]),
      "given" => for([value] <- inputs["given"], do: [normal_value(value)]),
      "listed" => for([list] <- inputs["listed"], do: [Enum.map(list, &Value.float(&1, :f32))])
    }
  end

  defp normal_value({:at, x}), do: {:at, Value.float(x, :f32)}
  defp normal_value({:wide, y}), do: {:wide, Value.float(y, :f64)}
  defp normal_value({:none}), do: {:none}

  @doc """
  Whether a value of an output's column is held as its type holds it:
  every float, at any depth, is the one term of its value at its width.
  """
  @spec held?(Herbrand.Reference.value(), IR.column_type()) :: boolean()
  def held?(value, {:min, type}), do: held?(value, type)
  def held?(value, type) when type in [:f32, :f64], do: Value.float(value, type) === value
  def held?(value, {:named, "floats"}), do: Enum.all?(value, &held?(&1, :f32))
  def held?({:at, x}, {:named, "reading"}), do: held?(x, :f32)
  def held?({:wide, y}, {:named, "reading"}), do: held?(y, :f64)
  def held?({:none}, {:named, "reading"}), do: true
  def held?(value, :symbol), do: is_binary(value)
  def held?(value, :int32), do: is_integer(value)

  @doc "The program with every term's constructor spelled in capitals."
  @spec respelled(IR.Program.t()) :: IR.Program.t()
  def respelled(%IR.Program{statements: statements}) do
    %IR.Program{
      statements:
        Enum.map(statements, fn
          %IR.Rule{heads: heads, body: body} = rule ->
            %{rule | heads: Enum.map(heads, &respell/1), body: Enum.map(body, &respell/1)}

          other ->
            other
        end)
    }
  end

  defp respell(%IR.Construct{constructor: name, args: args} = term),
    do: %{term | constructor: String.upcase(name), args: Enum.map(args, &respell/1)}

  defp respell(%IR.Atom{args: args} = atom), do: %{atom | args: Enum.map(args, &respell/1)}

  defp respell(%IR.Compare{left: left, right: right} = compare),
    do: %{compare | left: respell(left), right: respell(right)}

  defp respell(%IR.Aggregate{body: body} = aggregate),
    do: %{aggregate | body: Enum.map(body, &respell/1)}

  defp respell(%IR.Cons{head: head, tail: tail} = cell),
    do: %{cell | head: respell(head), tail: respell(tail)}

  defp respell(%IR.BinOp{left: left, right: right} = binop),
    do: %{binop | left: respell(left), right: respell(right)}

  defp respell(%IR.Call{args: args} = call), do: %{call | args: Enum.map(args, &respell/1)}

  defp respell(%struct{} = leaf)
       when struct in [IR.Var, IR.Wildcard, IR.Float, IR.Str, IR.Int, IR.Bool, IR.Nil],
       do: leaf
end
