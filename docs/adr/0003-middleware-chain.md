# ADR-0003: Cross-cutting concerns as a middleware chain

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

Every request needs work that is not about proxying: panic recovery, a request
ID (FR-3), an access log (FR-16) and metrics. Putting it all in the proxy
handler would mix concerns and make each one hard to test.

## Decision

Each concern is a middleware with the signature
`func(next http.Handler) http.Handler`. The proxy handler is wrapped by a chain,
outermost first: recover → request ID → access log → metrics → proxy.

## Alternatives considered

- **Everything inside the proxy handler** — fewer files at first, but it grows
  into one large function that is hard to read, test and change.
- **A third-party router or middleware library** — unnecessary; the standard
  `http.Handler` interface is enough (NFR-8).

## Consequences

- Each middleware is small and tested alone with `httptest`.
- Order matters and is defined in one place. Recovery is outermost so it catches
  panics from everything inside it.
- Middleware that needs the response status (access log, metrics) must wrap
  `http.ResponseWriter`; the wrapper must keep `http.Flusher` working for
  streamed responses.
