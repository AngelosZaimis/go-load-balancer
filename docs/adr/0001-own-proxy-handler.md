# ADR-0001: Own proxy handler on `http.Transport`

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

The balancer must forward requests (FR-1), set proxy headers (FR-2), apply
timeouts (FR-9) and retry failed attempts on a different backend (FR-10).
Go offers `httputil.ReverseProxy`, which handles forwarding well. A goal of the
project (G3) is to understand `net/http` internals, not only to use them.

## Decision

Write our own proxy handler. It builds the outgoing request, removes hop-by-hop
headers, calls `http.Transport.RoundTrip`, and copies the response back.
The retry loop lives in this handler. `httputil.ReverseProxy`'s source code is
used as a reference for edge cases.

## Alternatives considered

- **`httputil.ReverseProxy`** — less code and battle-tested. Rejected because
  retries do not fit its design: errors reach `ErrorHandler` after the attempt,
  and choosing another backend from there is awkward. It would also hide the
  mechanics this project exists to teach.

## Consequences

- We control the whole attempt loop, so retries, budgets and breakers fit cleanly.
- We must handle edge cases ReverseProxy already solves: hop-by-hop headers,
  `Connection`-listed headers, trailers, flushing of streamed responses.
  Each one gets a test, using ReverseProxy's behaviour as the reference.
- Risk of subtle bugs is higher; integration tests compare our handler's
  behaviour with ReverseProxy on the same requests.
