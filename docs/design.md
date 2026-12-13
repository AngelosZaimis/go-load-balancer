# go-load-balancer — Design Document

| | |
|---|---|
| **Status** | Draft |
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

_To be written._

## 6. Key decisions

_Recorded as ADRs in `docs/adr/`._

## 7. Milestones

_To be written._
