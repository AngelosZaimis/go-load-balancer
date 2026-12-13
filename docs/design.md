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

_To be written._

## 5. Architecture

_To be written._

## 6. Key decisions

_Recorded as ADRs in `docs/adr/`._

## 7. Milestones

_To be written._
