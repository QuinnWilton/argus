# Changelog

## Unreleased

The first release. Herbrand was built inside argus, the BEAM analyzer whose
rules it was written for, and leaves it as a package of its own; argus keeps
the history of every change before this one.

- `Herbrand.check/2` and `Herbrand.solve/3`: a program checked, and solved on
  the reference engine, from its module's name.
- The language: rule modules (`Herbrand.Rules`) and programs
  (`Herbrand.Program`), with components, typed and nominal columns, closed and
  sealed types, lattice and witness columns, preference, inline relations,
  demand, ranges, union values and lists, and limits. Every statement,
  built-in and diagnostic is in `docs/herbrand/reference.md`, and what a
  program means in `docs/herbrand/semantics.md`.
- The linker (`Herbrand.Link`) and the checker (`Herbrand.Check`), whose
  faults are `Herbrand.Diagnostic`s. Every diagnostic is in one table
  (`Herbrand.Diagnostic.Codes`) with a stable code, what it says, what to
  write instead and a program that shows it. The `:herbrand` Mix compiler
  checks every program a project defines.
- The reference engine (`Herbrand.Reference`), and the conformance suite an
  engine is held to (`Herbrand.Conformance`).
- Running on FlowLog, less the engine (`Herbrand.FlowLog`): the lowering
  passes (`Herbrand.Pass`), the program's text and manifest, its inputs as the
  files an engine reads, and the engine's files as the program's answer, in
  the shape the reference engine answers in.
- FlowLog's text read as a program (`Herbrand.Dl.Parser`) and a program
  written as rule modules (`Herbrand.Dl.Printer`).
