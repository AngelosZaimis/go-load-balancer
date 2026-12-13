# ADR-0002: Shared backend state as an immutable snapshot with atomic swap

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

Every request reads which backends are usable (FR-5). Many goroutines do this
at the same time, thousands of times per second. The health checker and
circuit breakers change it rarely: only when a backend goes up or down.
Unsynchronised access is a data race (NFR-6). Reads are on the hot path, so
the choice affects latency overhead (NFR-1) and throughput (NFR-2).

## Decision

The pool keeps the list of usable backends in an `atomic.Pointer` to an
immutable slice (copy-on-write):

- **Readers** call `Usable()`: a single atomic load, no lock.
- **Writers** build a new slice and swap it in. Writers are serialised by a
  mutex that readers never touch. A published slice is never modified.
- Per-request counters (active connections) are **not** part of the snapshot;
  each backend holds its own `atomic.Int64`.

## Alternatives considered

- **`sync.RWMutex`** — simple and familiar. Every request still takes the read
  lock, which updates shared memory and can cause contention across CPU cores.
- **Owner goroutine with channels** — removes races by design, but every request
  waits for one goroutine to answer, which becomes a bottleneck under load.

## Consequences

- Reads are as cheap as possible and never block, even while state changes.
- A request may use a snapshot that is a few microseconds old. This is
  acceptable: health information is already seconds old by nature.
- Each state change allocates a new slice. Changes are rare and lists are small,
  so the cost is negligible.
- **Verification:** a benchmark will compare all three approaches under
  parallel load (`b.RunParallel`) with `-cpu 1,4,8`. If the results contradict
  this decision, a new ADR will supersede this one.
