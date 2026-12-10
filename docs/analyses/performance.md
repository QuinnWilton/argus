# Performance

[Bug-class catalog](../bug-classes.md)

Loops whose cost grows with their data or with their process's life, after
the Erlang efficiency guide's chapters on lists and processes. The analysis
does not run by default: ask for it by name (`analyses: [:default,
:performance]`).

## Lists appended to in a loop

`append_in_loop` · **warning**

A list a loop carries and appends to with `++` (or `:lists.append/2`).
`++` copies its left operand, so a loop that appends to what it carries
copies the list once for every element it adds, and its time is quadratic
in the list's length. The analysis reports three forms:

- **`recursion`:** a function that hands `acc ++ [x]` back to its own call,
  in the parameter `acc` came from.
- **`reduce`:** a fold's fun that answers `acc ++ [x]` (`Enum.reduce`, `for
  ..., reduce:`, `List.foldl`, `:lists.foldl`).
- **`body`:** a function that appends to what its own call answered
  (`f(t) ++ [h]`). Over a tree (`f(left) ++ f(right)`) it is quadratic in
  the depth of the tree's left side.

The append is followed through the copies of a register, back from each
call of the function itself and each return. A function reports once,
however many appends it makes.

Three cases are not reported:
- a call of the function itself handed a literal (`f(source, [])`), which
  picks a clause that answers without calling again;
- a list the function matches by its length (`set([_, key, value] = args)`
  calling `set(args ++ [0])`), which lands on a clause for the longer list.
- a fold over a list whose length the code fixes: a literal or a module
  attribute, a struct's fields (`Map.from_struct/1`), or what a function
  answering only such a list answers (`Settings.methods()`). Its appends
  copy a list no longer than the code wrote.

Prepend instead (`[x | acc]`) and reverse once when the loop ends.

Beyond a length the code fixes, the analysis does not know how long a list
grows. Many appends it reports over real projects are true and cheap: a
list read from configuration through the project's own helper, a few
attachments, a relationship path a handful deep. Read each with the list's
size in mind.

## A receive loop that grows the stack

`receive_loop_grows` · **warning**

A function that receives and calls itself, but not as the last thing it
does: inside a `try`, or with work after the call. Each time it loops
leaves a frame on the stack, which grows for as long as the loop runs. A
loop that calls itself on an empty mailbox to compare its answer with its
arguments (`after 0 -> case loop(a) do ^a -> ...`) never returns once
nothing arrives: it grows the stack until the process runs out of memory.
Make the call the last expression of the clause.

Only a function calling itself is read; a loop through a second function
(`loop` calling `handle` calling `loop`) is not.

## Implementation

[Rules](https://github.com/QuinnWilton/argus/blob/main/lib/argus/rules/analyses/performance.ex) · [Output schema and finding builder](https://github.com/QuinnWilton/argus/blob/main/lib/argus/analyses/performance.ex) · [Extractor](https://github.com/QuinnWilton/argus/blob/main/lib/argus/extractors/performance.ex).
