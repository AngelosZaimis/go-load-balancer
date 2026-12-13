# Architecture Decision Records

An ADR records one significant decision: the situation, what we chose, what
else we considered, and what follows from it. ADRs are never rewritten after
they are accepted; a later ADR can supersede an earlier one.

## Format

Each file is `NNNN-short-title.md` with these sections:

- **Status** — Proposed, Accepted, or Superseded by ADR-NNNN
- **Context** — the problem and the forces at play
- **Decision** — what we chose
- **Alternatives considered** — the other options and why they lost
- **Consequences** — what becomes easier, what becomes harder, and how we will verify it

## Index

| ADR | Title | Status |
|---|---|---|
| [0001](0001-own-proxy-handler.md) | Own proxy handler on `http.Transport` | Accepted |
| [0002](0002-shared-state-snapshot.md) | Shared backend state as an immutable snapshot with atomic swap | Accepted |
| [0003](0003-middleware-chain.md) | Cross-cutting concerns as a middleware chain | Accepted |
| [0004](0004-config-yaml-own-env-layer.md) | Configuration with yaml.v3 and our own env layer | Accepted |
