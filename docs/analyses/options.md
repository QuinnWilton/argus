# Options

[Bug-class catalog](../bug-classes.md)

Keyword options a call writes that the function it calls never reads. The
analysis does not run by default: ask for it by name (`analyses:
[:default, :options]`).

## An option nothing reads

`unread_option` · **warning**

A call hands a function a keyword list holding a key, written in the code
(`run(job, timout: 100)`, `[timeout: t | opts]`), and neither the function
nor any function it hands the list on to reads that key. The option does
nothing: a misspelt key, a key the callee misspells, or a setting threaded
to a function that does not take it.

A key is read by `Keyword.get/2,3`, `fetch/2`, `fetch!/2`, `has_key?/2`,
`pop/2,3`, `take/2`, `opts[:key]`, `:proplists.get_value/2,3` and
`:lists.keyfind/3`. A key a function deletes, drops or validates
(`Keyword.validate!/2`) counts as read. The list is followed through
`Keyword.merge/2`, `put/3`, `delete/2`, `++` and the rest `Keyword.pop/2`
answers, and into every function of the program it is handed to.

Where any key may matter, nothing is reported:
- the list reaches a function outside the program (`GenServer.start_link/3`,
  a library, `apply/3`);
- a function returns it, stores it, captures it in a closure, walks it, or
  reads a key it computes;
- the call's list is handed elsewhere too, and is a bag of options for
  every function it reaches;
- the call is in a function the compiler or a macro writes (`__using__/1`,
  a DSL's `__verify__`-style hook), which hands on what a `use` was given.

A key a caller passes to the program's public API from outside it is not
seen: only calls inside the analyzed code are. Validate the options a
public function takes (`Keyword.validate!/2`) to refuse an unknown key at
run time.

## Implementation

[Rules](https://github.com/QuinnWilton/argus/blob/main/lib/argus/rules/analyses/options.ex) · [Output schema and finding builder](https://github.com/QuinnWilton/argus/blob/main/lib/argus/analyses/options.ex) · [Extractor](https://github.com/QuinnWilton/argus/blob/main/lib/argus/extractors/options.ex).
