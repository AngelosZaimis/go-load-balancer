# go-load-balancer — Design Document

| | |
|---|---|
| **Status** | Accepted |
| **Author** | Angelos Zaimis |
| **Last updated** | 2026-12-13 |

## 1. Problem

Production load balancers such as HAProxy, Envoy and NGINX are used every day,
but they are large and hard to learn from. Most engineers know *what* they do
but not *how* they do it: how a request is forwarded, how a dead backend is
detected, how a failure is contained so it does not cascade.

go-load-balancer is an HTTP load balancer built from scratch to understand and
demonstrate those mechanisms, and the engineering practices and Go internals
behind them.

## 2. Goals and non-goals

### Goals

**G1 — Show how a real load balancer works.**
Implement the core mechanisms of a production L7 load balancer, each one
small enough to read in one sitting:

- Reverse proxying with connection reuse
- Pluggable balancing strategies (round robin, weighted, least connections, consistent hashing)
- Active health checks (probing) and passive health checks (observing real traffic)
- Failure handling: timeouts, retries with a budget, circuit breaking
- Graceful shutdown and connection draining
- Configuration from file and environment, validated at startup

**G2 — Demonstrate senior engineering practice.**
Every part should be built the way a senior engineer would build it at work:

- Clear package boundaries and small interfaces
- Tests at every level: unit, table-driven, race-detector, fuzz, integration, benchmarks
- Observability: structured logs, metrics, and a dashboard
- Decisions recorded as ADRs (why, not only what)
- Automated CI: lint, test, build, container image

**G3 — Understand Go internals through real problems.**
Use the load balancer as a lab to measure and explain how Go works underneath,
proving claims with benchmarks and profiles rather than assumptions:

- Goroutines and the scheduler (G-M-P model) under concurrent load
- Channels vs. mutexes vs. atomics: when each is right, measured
- `context` propagation and cancellation through a request
- Memory: allocation, escape analysis, `sync.Pool`, garbage collector impact
- `net/http` internals: connection pooling, keep-alives, `httputil.ReverseProxy`
- Profiling with `pprof` and tracing with `go tool trace`

### Non-goals

These are explicitly out of scope, to keep the project focused and finishable:

- **Production use.** This is a learning and demonstration project.
- **L4 (TCP/UDP) balancing.** Only HTTP (L7). May be revisited as a stretch goal.
- **TLS termination.** Backends and clients use plain HTTP.
- **High availability of the balancer itself.** A single instance; no clustering or failover.
- **Dynamic service discovery** (Consul, Kubernetes API). Backends come from configuration.
- **HTTP/2 to backends, HTTP/3, WebSockets.**
- **An admin UI.** Metrics and logs are the interface.

## 3. Learning map

Each feature is chosen because it teaches something in all three areas.
This table is the project's backbone: if a feature does not teach anything
new, it does not belong here.

| Feature | Load balancing concept | Engineering principle | Go internals |
|---|---|---|---|
| Minimal server + graceful shutdown | Connection draining | Separation of `main` and `run`, error handling | Signals, `context`, goroutine lifecycle |
| Configuration | Static backend pools | Validate early, fail fast; 12-factor config | Struct tags, reflection basics |
| Reverse proxy | L7 proxying, hop-by-hop headers | Single responsibility, small interfaces | `net/http` transport, connection pooling |
| Balancing strategies | Round robin, weighted, least connections, consistent hashing | Strategy pattern, open/closed principle | `sync/atomic`, mutex vs. atomic benchmarks |
| Active health checks | Probing, thresholds, flapping | Background workers, testability with fakes | Tickers, goroutine leaks, `go test -race` |
| Passive health checks + circuit breaker | Outlier detection, failure isolation | State machines, explicit state transitions | Lock contention, `pprof` mutex profile |
| Timeouts + retries with budget | Retry storms, idempotency | Resilience patterns, defensive defaults | `context` deadlines and cancellation |
| Metrics + dashboard | Golden signals (latency, traffic, errors, saturation) | Observability, instrumenting without coupling | Allocation cost, escape analysis, `sync.Pool` |
| Load testing + profiling | Tail latency (p99), throughput | Measure before optimizing | Scheduler, GC, `go tool trace` |
| Container + CI | Deployment, health probes | Automation, reproducible builds | Static binaries, `CGO_ENABLED=0` |

## 4. Requirements

Every requirement has an ID so that tests, PRs and ADRs can refer to it
(for example "covers FR-4"). Each one is written so that it can be checked:
if we cannot write a test or a measurement for it, it is not a requirement yet.

### 4.1 Functional requirements

**Proxying**

- **FR-1 — Forward requests.** Every request on the proxy port is forwarded to one
  selected backend with its method, path, query, headers and body unchanged,
  and the backend's response is returned to the client.
- **FR-2 — Correct proxy headers.** Hop-by-hop headers (such as `Connection`) are
  removed, and `X-Forwarded-For`, `X-Forwarded-Proto` and `X-Forwarded-Host` are set.
- **FR-3 — Request ID.** Each request carries an `X-Request-ID`. If the client sent
  one it is kept; otherwise one is generated. It is passed to the backend and logged.

**Backend selection**

- **FR-4 — Balancing strategies.** The strategy is chosen in configuration:
  round robin, weighted round robin, least connections, or consistent hashing
  (on a configured header or the client IP).
- **FR-5 — Only usable backends.** A backend is selected only if it is healthy
  (FR-6) and its circuit breaker is not open (FR-7).
- **FR-6 — Active health checks.** Each backend is probed with `GET <path>` every
  `interval`, with a `timeout`. It becomes unhealthy after `N` consecutive failures
  (default 3) and healthy again after `M` consecutive successes (default 2).
- **FR-7 — Circuit breaker (passive health).** Failures in real traffic
  (connection errors, timeouts, 5xx) are counted per backend. After a threshold the
  breaker opens and the backend gets no traffic; after a cooldown it lets a limited
  number of trial requests through (half-open) and closes again if they succeed.
- **FR-8 — No backend available.** If no backend is usable, the client gets
  `503 Service Unavailable` with a JSON error body, immediately, without waiting.

**Failure handling**

- **FR-9 — Timeouts.** Each attempt to a backend has a timeout, and the whole
  request has an overall deadline. If the client disconnects, the backend request
  is cancelled.
- **FR-10 — Safe retries.** A failed attempt is retried on a *different* backend,
  only for idempotent methods (`GET`, `HEAD`, `OPTIONS`, `PUT`, `DELETE`),
  up to a maximum number of attempts.
- **FR-11 — Retry budget.** Retries are capped at a share of total traffic
  (default 20%), so that retries cannot multiply load during an outage.

**Operations**

- **FR-12 — Separate admin port.** Operational endpoints are served on their own
  port, never on the proxy port, so they cannot clash with backend paths:
  `/healthz` (liveness), `/readyz` (readiness), `/metrics` (Prometheus) and
  `/debug/pprof` (profiling, disabled by default).
- **FR-13 — Readiness.** `/readyz` returns `200` only when at least one backend is
  usable and the balancer is not shutting down; otherwise `503`.
- **FR-14 — Graceful shutdown.** On `SIGTERM` or `SIGINT` the balancer fails
  readiness, stops accepting new connections, and lets in-flight requests finish
  within a drain timeout before exiting.
- **FR-15 — Configuration.** Configuration comes from a YAML file, with
  environment variables overriding individual values. Invalid configuration
  (bad URL, duplicate backend, weight ≤ 0, no backends) stops startup with a
  clear error and a non-zero exit code.
- **FR-16 — Access log.** One structured JSON log line per request with: request ID,
  method, path, status, selected backend, number of attempts and duration.

### 4.2 Non-functional requirements

Performance numbers are **initial targets** for a developer laptop with local
backends. They are measured in the first benchmark milestone, and revised with
the results recorded in an ADR. The hardware used is always documented.

- **NFR-1 — Low overhead.** The balancer adds at most **1 ms at p99** compared with
  calling a backend directly, at 5,000 requests per second.
- **NFR-2 — Throughput.** At least **10,000 requests per second** with 3 backends
  and no errors.
- **NFR-3 — Fast failure detection.** A dead backend stops receiving traffic within
  **3 health-check intervals**, and sooner through the circuit breaker.
- **NFR-4 — No dropped requests on shutdown.** Zero in-flight requests fail during
  graceful shutdown (verified by an integration test).
- **NFR-5 — No goroutine leaks.** After load stops, the goroutine count returns to
  its starting level (verified by a test).
- **NFR-6 — Race-free.** All tests pass with `go test -race`.
- **NFR-7 — Bounded memory.** Memory does not grow over a 10-minute sustained load
  test; allocations per proxied request are measured by a benchmark and tracked.
- **NFR-8 — Minimal dependencies.** The standard library is used first. Every
  external dependency is justified in an ADR.
- **NFR-9 — Reproducible.** The full demo (balancer, backends, metrics, dashboard)
  starts with one command, and CI runs vet, lint, race tests and the container
  build on every pull request.

## 5. Architecture

### 5.1 Overview

The balancer runs two HTTP servers in one process (FR-12):

- the **proxy server** (`:8080`) forwards every request to a backend;
- the **admin server** (`:9090`) serves `/healthz`, `/readyz`, `/metrics` and `/debug/pprof`.

```mermaid
flowchart LR
    client([Client]) --> mw

    subgraph proxyserver["Proxy server :8080"]
        mw["Middleware chain<br/>recover · request ID · access log · metrics"] --> proxy["Proxy handler<br/>select · forward · retry"]
    end

    proxy --> strategy["Strategy<br/>round robin · weighted ·<br/>least conn · consistent hash"]
    proxy --> pool["Pool<br/>usable snapshot"]
    proxy --> breaker["Circuit breakers<br/>one per backend"]
    proxy -->|HTTP| backends[(Backends)]

    health["Health checker<br/>one goroutine per backend"] -->|probe| backends
    health -->|state change| pool
    breaker -->|state change| pool

    ops([Operator / Prometheus]) --> admin["Admin server :9090<br/>healthz · readyz · metrics · pprof"]
    admin --> pool
```

### 5.2 Packages

Each package has one job. Dependencies point one way, towards `backend`,
which depends on nothing else in the project, so there are no import cycles.

| Package | Responsibility | Requirements |
|---|---|---|
| `cmd/balancer` | `main` and `run`: load config, wire components, start and stop servers | FR-14 |
| `internal/config` | Load YAML (yaml.v3), apply environment overrides, validate | FR-15 |
| `internal/backend` | One backend: URL, weight, health state, active-connection counter (atomic) | FR-5 |
| `internal/pool` | All backends, plus the **usable snapshot** read on every request | FR-5, FR-8 |
| `internal/strategy` | Balancing strategies behind one small interface | FR-4 |
| `internal/health` | Active health checks: probe, thresholds, report state changes | FR-6, NFR-3 |
| `internal/breaker` | Circuit breaker per backend: closed → open → half-open | FR-7 |
| `internal/proxy` | The proxy handler: pick, forward over `http.Transport`, retry | FR-1, FR-2, FR-9, FR-10 |
| `internal/retry` | Retry budget shared by all requests | FR-11 |
| `internal/middleware` | Request ID, access log, metrics, panic recovery | FR-3, FR-16 |
| `internal/admin` | Admin server routes, readiness logic | FR-12, FR-13 |
| `internal/metrics` | Metric definitions and registry (library chosen in an ADR when built) | FR-12 |

### 5.3 Core interfaces

Interfaces are small and defined by the package that **uses** them (the Go way),
so each part can be tested with a fake.

```go
// internal/strategy — chooses one backend from the candidates it is given.
// It does not know about health: the pool has already filtered the list.
type Strategy interface {
    Pick(r *http.Request, candidates []*backend.Backend) (*backend.Backend, error)
}

// internal/proxy — what the proxy needs from the pool.
type BackendSource interface {
    Usable() []*backend.Backend // lock-free read of the current snapshot
}

// internal/proxy — what the proxy needs from a circuit breaker.
type Breaker interface {
    Allow() bool          // may a request go to this backend now?
    Record(success bool)  // report the outcome of an attempt
}
```

### 5.4 Shared state: snapshot and atomic swap

Backend health is read on every request but changes rarely, so the pool uses
**copy-on-write** ([ADR-0002](adr/0002-shared-state-snapshot.md)):

- The pool holds the list of usable backends behind an `atomic.Pointer`.
  Requests call `Usable()`, which is one atomic load: no lock, no waiting.
- When a backend's health or breaker state changes, the pool builds a
  **new** list and swaps it in. The old list is never modified, so a request
  still holding it stays safe. Writers are rare and are serialized by a mutex,
  which readers never touch.
- Values that change on **every** request (active connections for least
  connections) are not in the snapshot: each backend keeps its own atomic counter.

### 5.5 Request flow

```mermaid
sequenceDiagram
    autonumber
    participant C as Client
    participant M as Middleware
    participant P as Proxy handler
    participant S as Strategy
    participant B as Backend

    C->>M: HTTP request
    M->>M: recover, set X-Request-ID, start timer
    M->>P: request
    loop until success, or attempts / retry budget exhausted
        P->>P: candidates = pool.Usable() minus backends already tried
        P->>S: Pick(request, candidates)
        S-->>P: backend
        P->>P: breaker.Allow()? acquire connection counter
        P->>B: Transport.RoundTrip (per-attempt timeout)
        B-->>P: response or error
        P->>P: breaker.Record(result), release counter
    end
    P-->>M: response (or 502 / 503 JSON error)
    M->>M: write access log, record metrics
    M-->>C: response
```

Rules for the proxy handler:

- **No usable backend:** answer `503` immediately (FR-8).
- **Retry only when safe:** the method is idempotent (FR-10), the retry budget
  allows it (FR-11), and **no part of the response has been sent to the client yet**.
  Once bytes are written, a retry would corrupt the response.
- **Request bodies:** to retry, the body must be read again. Bodies of
  retry-eligible requests are buffered up to 1 MiB; larger requests are sent
  once without retry.
- **Cancellation:** every attempt uses the client's request `context` plus a
  per-attempt timeout, so a client that disconnects cancels the backend call (FR-9).

### 5.6 Concurrency model

| Goroutine | Started by | Stops when |
|---|---|---|
| One per incoming connection | `net/http` | the connection closes |
| One health checker per backend | `run` | the root context is cancelled |
| Proxy server and admin server | `run` | `Shutdown` is called |
| Signal handling | `signal.NotifyContext` | process exit |

Every long-lived goroutine receives the root `context` and returns when it is
cancelled. This is how NFR-5 (no goroutine leaks) is met and tested.

### 5.7 Shutdown sequence

On `SIGTERM`/`SIGINT` (FR-14, NFR-4):

1. Mark the balancer as draining, so `/readyz` returns `503` and load
   balancers in front of us stop sending new traffic.
2. `Shutdown` the proxy server: stop accepting connections and wait for
   in-flight requests, up to the drain timeout.
3. Cancel the root context: health checkers stop.
4. `Shutdown` the admin server last, so metrics stay visible during the drain.

## 6. Key decisions

Significant decisions are recorded as ADRs in [`docs/adr/`](adr/):

- [ADR-0001](adr/0001-own-proxy-handler.md) — Own proxy handler on `http.Transport`
- [ADR-0002](adr/0002-shared-state-snapshot.md) — Shared backend state as an immutable snapshot with atomic swap
- [ADR-0003](adr/0003-middleware-chain.md) — Cross-cutting concerns as a middleware chain
- [ADR-0004](adr/0004-config-yaml-own-env-layer.md) — Configuration with yaml.v3 and our own env layer

## 7. Milestones

The build order follows three rules:

1. **Walking skeleton first.** The first milestones produce a balancer that runs
   end to end, however simple. Every later milestone adds to something that works.
2. **Every milestone is shippable.** It ends with passing CI, a demo you can run,
   and the requirements it covers checked by tests.
3. **See it before you harden it.** Observability comes before resilience, so
   retries and circuit breakers can be watched working, not just assumed.

Each milestone is split into several small pull requests.

### M0 — Foundations

- **Delivers:** Go toolchain version, `Makefile` (build, test, lint), golangci-lint
  configuration, GitHub Actions CI running vet, lint and `go test -race` on every PR.
- **Covers:** NFR-6, NFR-9 (CI part)
- **Learn:** CI as a quality gate, static analysis, the race detector.
- **Done when:** a PR shows green CI checks, and CI is required by branch protection.

### M1 — Walking skeleton

- **Delivers:** `cmd/balancer` with `main`/`run`, proxy and admin servers,
  `/healthz`, graceful shutdown.
- **Covers:** FR-12 (partly), FR-14, NFR-4
- **Learn:** process lifecycle, signals, `context` cancellation, server timeouts.
- **Done when:** both servers start, `/healthz` answers, and a test proves an
  in-flight request completes during shutdown.

### M2 — Configuration

- **Delivers:** `internal/config`: YAML loading, `BALANCER_*` overrides, validation.
- **Covers:** FR-15 ([ADR-0004](adr/0004-config-yaml-own-env-layer.md))
- **Learn:** fail fast, table-driven tests, fuzzing the parser.
- **Done when:** every invalid case in FR-15 has a test that fails startup with a clear message.

### M3 — Single-backend proxy

- **Delivers:** `internal/proxy` forwarding to one backend over `http.Transport`,
  hop-by-hop header handling, `X-Forwarded-*`, per-attempt timeout, cancellation.
- **Covers:** FR-1, FR-2, FR-9 ([ADR-0001](adr/0001-own-proxy-handler.md))
- **Learn:** `net/http` internals, connection pooling and keep-alive, streaming responses.
- **Done when:** behaviour matches `httputil.ReverseProxy` on a shared set of test cases.

### M4 — Pool and round robin

- **Delivers:** `internal/backend`, `internal/pool` with the usable snapshot,
  `Strategy` interface, round robin, `503` when no backend is usable.
- **Covers:** FR-4 (round robin), FR-5, FR-8 ([ADR-0002](adr/0002-shared-state-snapshot.md))
- **Learn:** `atomic.Pointer`, copy-on-write, the memory model, benchmarking with `b.RunParallel`.
- **Done when:** the snapshot vs. RWMutex vs. channel-owner benchmark is run and
  its results recorded, confirming or superseding ADR-0002.

### M5 — Active health checks and readiness

- **Delivers:** `internal/health` (probe, thresholds), `/readyz`.
- **Covers:** FR-6, FR-13, NFR-3, NFR-5
- **Learn:** tickers, background workers, goroutine-leak testing, fake clocks for deterministic tests.
- **Done when:** a stopped backend stops receiving traffic within 3 intervals,
  and a test proves no goroutines are left after shutdown.

### M6 — Observability

- **Delivers:** middleware chain (recover, request ID, access log, metrics),
  `/metrics`, `/debug/pprof` behind a flag; ADR choosing the metrics library.
- **Covers:** FR-3, FR-12, FR-16 ([ADR-0003](adr/0003-middleware-chain.md))
- **Learn:** the golden signals, wrapping `http.ResponseWriter` safely, allocation cost of instrumentation.
- **Done when:** every request produces one access-log line and updates request,
  error and latency metrics.

### M7 — More strategies

- **Delivers:** weighted round robin, least connections, consistent hashing.
- **Covers:** FR-4 (complete)
- **Learn:** smooth weighted round robin, atomic counters, hash rings and virtual nodes.
- **Done when:** each strategy has distribution tests and benchmarks; a demo shows
  traffic shifting when weights change.

### M8 — Resilience

- **Delivers:** `internal/breaker`, retries on another backend, `internal/retry` budget.
- **Covers:** FR-7, FR-10, FR-11
- **Learn:** state machines, idempotency, retry storms, testing failure with fault-injecting backends.
- **Done when:** with one backend failing, clients see no errors for idempotent
  requests, the breaker opens and recovers, and retries never exceed the budget.

### M9 — Demo environment

- **Delivers:** Dockerfile, a test backend with configurable latency and errors,
  Docker Compose with Prometheus and Grafana, a scripted demo.
- **Covers:** NFR-9
- **Learn:** multi-stage builds, static binaries, container health probes, dashboards.
- **Done when:** `make demo` starts everything with one command and the dashboard
  shows traffic, a backend failure, the breaker opening, and recovery.

### M10 — Performance lab

- **Delivers:** load-test tool, profiles (CPU, memory, mutex, block), execution traces,
  a performance report; ADRs for any optimisation made.
- **Covers:** NFR-1, NFR-2, NFR-7
- **Learn:** tail latency, `pprof`, `go tool trace`, escape analysis, the scheduler and GC under load.
- **Done when:** NFR-1, NFR-2 and NFR-7 are measured, the results and hardware
  are documented, and each optimisation is backed by before/after numbers.

### After M10

A final pass on the README for readers of the portfolio: what the project shows,
how to run the demo, and links to the design, ADRs and performance report.
