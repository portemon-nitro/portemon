# Test Agent Guidance

Read root `AGENTS.md`. This file owns the standing test-design, runner, layer, and capability
rules for the repository; exact behavior remains in the test runner and its suites.

## What tests should protect

- Test externally observable behavior, relationships between values, ownership/lifecycle
  contracts, and architecture boundaries that are intentionally normative. For source-fidelity
  work, assert the source invariant: preserve meaningful source layer/primitive distinctions
  and exact task/state boundaries instead of encoding a flattened implementation model or
  permissive timing.
- Do not write change-detector tests that fail because expected-to-change catalogs, counts,
  generated lists, version literals, or equivalent data were updated normally.
- Do not read production source text to prove a deleted symbol/string stays absent. If a
  deletion preserves no behavioral or intentional architecture invariant, it needs no
  permanent regression test.
- Structural tests are appropriate when structure itself is the contract, such as forbidden
  dependency directions. Prefer mechanical/static checks with low false-positive rates.

## Test at the owning boundary

- Use the cheapest layer that can prove the behavior. Validation, state transitions, and
  failure branches usually belong below acceptance when production composition is not the
  contract.
- Use real composition when discovery/wiring, persistence, ROM-derived loading, graphics host
  integration, or a production flow is what could fail. A hand-assembled mock graph cannot
  prove the real entry path.
- When a high-level scenario finds a bug that can be isolated at a lower owner, put the
  regression at that lower layer unless the high-level composition also failed independently.
- Required production collaborators remain required. Improve a fake or inject failure at a
  real boundary instead of adding test-only production fallbacks. When a lifecycle or error
  contract tightens, update its fakes to mirror the new semantics so they catch consumer
  violations, not just happy-path borrows.

## Failure and lifecycle evidence

Stateful, cached, resource-owning, publication, or asynchronous behavior needs at least one
material failure or multi-step sequence test when the contract depends on sequencing. Useful
questions include:

- What happens when acquisition N fails after earlier acquisitions succeeded?
- Does replacing state dispose the old state exactly once?
- Can a stale/late operation publish after ownership moved?
- Does failure preserve the last known-good artifact/state?
- Can independent consumers mutate shared cached state inconsistently?

Do not multiply cases mechanically; choose the sequence that actually distinguishes correct
ownership from the plausible bug.

## Test economy

- Tests are permanent code and runtime cost. Before adding one, find the existing test owner
  and strengthen it when that expresses the same contract more clearly.
- A new test earns existence by protecting a materially distinct behavior/failure/composition
  contract, not by producing another test name for the same setup.
- Amortize expensive boot, ROM decode, compilation, fixture construction, and long simulated
  flows. Prefer one scenario with related postconditions over repeating the journey.
- Parameter matrices need evidence that the varied dimension can change behavior.
- Treat material runtime growth in expensive layers as a design regression; simplify or state
  the unique coverage it buys.

## Runner and discovery

- Native runtime tests are owned by `runtime/tests` and run through `scripts/runtime.sh
  test`; the actual-host fixture must run in the unpublished custom LÖVE test host. Do not
  substitute stock LÖVE or a mocked host for module, Data, or physical I/O lifecycle evidence.
  `scripts/test.sh` is the Lua/application evidence entry point and `scripts/runtime.sh test`
  is the native/host evidence entry point; sanitizer runs use the isolated native test build
  (`scripts/runtime.sh test --sanitizers`) and never produce distributable runtime artifacts.
  `scripts/test.sh` reaches the verified embedded runtime through `scripts/runtime.sh
  ensure` resolution (via the `exec` path: verified local installation, matching canonical
  pin, or source build); the empty canonical pin source-builds, and a matching but
  unavailable canonical artifact fails with the explicit `scripts/runtime.sh build
  --target <id>` recovery instead of any fallback host. `scripts/runtime.sh test` does
  not resolve an installation: it builds the unpublished host-test profiles directly
  (`host-tests-release`, plus debug/sanitized under `--sanitizers`) and runs the
  actual-host fixture in that test host, never publishing a distributable runtime.
  Lint classification (`scripts/runtime.sh changes`) needs no native tooling on Lua-only
  changes, while committed native or gate changes require the full native gates above.
  A native-composition test must load the real `portemon.runtime` module and read results
  through the current native store/reader, not a fake producer.

- `scripts/test.sh` is the only Lua/application test entry point (native runtime tests use
  `scripts/runtime.sh test`, above). A plain run executes the
  regular suites used for routine development; the runner's own suites are
  excluded from it. `scripts/test.sh --self-test` executes only the
  runner's own suites and prepares no product fixture. `scripts/test.sh
  --full-corpus-census` executes only the exhaustive full-corpus census
  suites. The runner-only and corpus modes are exclusive: they combine with
  neither each other nor an explicit source. Use `--filter` and `--layer`
  for focused local evidence; use the full available suite at
  integrated/branch gates. Target a topic with
  `scripts/test.sh --tag <tag>`.
- The corpus flag is NOT for regular work verification: the shell demands an
  explicit manual yes, warns that the census uses significant resources
  (over 14 GiB of RAM has been observed), and builds the complete derived
  closure from a user-owned dump. Never gate a change, a commit, or a
  deliverable on it, and never run it in CI.
- Seed the private ROM test cache once with
  `scripts/test.sh --rom-source <path-to-nds-or-zip>`; later plain runs reuse
  that last successful private selection and never prepare the product cache.
  Repeat the seed command to rerun against the reused cache, and add `--fresh`
  for a real cold import into an owned temporary root. Suites declare their
  exact derived requirements in `derivedAssets`; only the selected union is
  prepared, and only an explicitly selected complete scope builds the whole
  corpus. Every preparation runs the common builder under the working-tree
  development identity, which alone issues the invocation receipt the test
  entrypoint validates before any suite setup; an explicit release smoke test
  stays a separate CLI invocation.
- Runner-prepared derived fixtures are read-only while suites run. A suite
  that needs writes borrows the real dump read-only and directs its
  cache/publication backend to a private fixture it owns; no suite rebuilds
  the shared root, reacquires the parent lock, or mutates another process's
  cache.
- Test modules are discovered recursively from roots in `tests/run.lua`; do not add a manual
  registry. A suite's layer comes from its discovery root.
- Suites declare required `capabilities`. Optional unavailable capability uses
  `context:skip(reason)`; a normal return is a pass, never a skip.
- Prepared-cache capabilities describe proof, never hidden requirements:
  `derived_assets` needs a non-empty `derivedAssets` closure (the `bootstrap`,
  `new-game-intro`, `field-planning`, and `field-runtime` milestone scopes, the
  `complete` scope, or canonical `kind:key` pairs); `complete_derived_cache`
  needs `complete` in that closure plus the explicit corpus tier. The runner
  derives both capabilities from `derivedAssets`; a declared `derived_cache`
  name has no special meaning and does not request preparation.
- Unit tests use synthetic data. ROM-dependent facts live in ROM/acceptance/source-E2E layers
  and use user-owned dumps without committing commercial data.
- Fast ROM coverage uses small hand-picked representative cases local to the
  behavior they exercise. There is no automatic curator; revisit those case
  lists when supporting another game or corpus.
- CI does not provide the user's ROM. A green CI run does not prove a ROM/acceptance contract
  whose required capability was unavailable.
- A full test command uses up to four process workers automatically; focused layer, filter, and
  tag commands stay serial, as does the runner-only run. Use `--serial` for serial diagnostics
  and equivalence checks. Graphics, acceptance, and ROM remain single-lane, and suite hooks are
  process-local; workers must not concurrently mutate shared cache state.
