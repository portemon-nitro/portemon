# ADR: Small allocation failures end the process

**Status:** Accepted
**Date:** 2026-12-24
**Scope:** Memory allocation failure in the native runtime (`runtime/`).

## Context

Recovering from every failed allocation needs a rollback path at each point that
changes state. Those paths are large, are almost never executed, and cannot be
trusted: reporting the failure usually allocates again. A failed request for a few
bytes also means that the rest of the process, including LÖVE and LuaJIT, is about
to fail as well.

A failed request for a large buffer is different. Its size often comes from a file,
so it can be wrong or simply too big while the process is otherwise healthy.

## Decision

- **Small allocations are fatal.** Containers, strings, errors, queue entries,
  shared-pointer control blocks and other bookkeeping are allocated without a
  recovery path. If one fails, the process ends. State may be half-updated at that
  moment, because nothing runs afterwards.
- **Input-sized buffers are recoverable.** When the size comes from a ROM, a
  snapshot, a recipe or a decoded header, first check it against a limit or the
  remaining input. Then allocate through the one shared helper that turns
  `std::bad_alloc` and `std::length_error` into a failed `Result`.
- **There is one fatal path.** Thread entry points and the Lua bridge boundary catch
  `std::bad_alloc`, write one fixed message without allocating, and abort. No other
  code catches it, except the helper above. It never unwinds through a Lua frame.
- **Ordinary failures keep their guarantees.** Invalid input, failed I/O,
  cancellation and conflicts still leave the last committed state intact.
- **Files stay safe.** Snapshots and imports are written to a stage file and then
  rotated, so ending the process at any moment leaves the previous file valid, and
  a leftover stage file never blocks a later write.

## Alternatives considered

- **Recover everywhere:** the previous rule. High cost in code and tests, for a
  guarantee that error reporting itself could break.
- **Make everything fatal:** simpler still, but a damaged snapshot or ROM could then
  end the process instead of being rejected.

## Consequences

- Unsaved game progress is lost if the process ends this way.
- 32-bit builds are the most exposed, because address space runs out first. Peak
  memory there has to stay well below the limit.

## Revisit when

- crash reports show the fatal message on supported devices, or
- a platform requires the process to survive memory pressure.
