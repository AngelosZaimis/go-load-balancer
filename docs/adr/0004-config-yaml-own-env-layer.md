# ADR-0004: Configuration with yaml.v3 and our own env layer

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

Configuration comes from a YAML file with environment variable overrides, and
invalid configuration must stop startup with a clear error (FR-15). NFR-8
requires the standard library first and a justification for each dependency.
In the previous version of this project, viper's implicit env-name mapping
caused a bug: variables such as `HTTP_ADDR` were silently ignored.

## Decision

- Parse YAML with `gopkg.in/yaml.v3`, with unknown fields rejected
  (`KnownFields(true)`), so typos in the file are errors, not silently ignored.
- Apply environment overrides with our own small layer: an explicit, documented
  list of variables mapped to fields. Unknown `BALANCER_*` variables are errors.
- Validate the final configuration in one `Validate()` method that reports all
  problems at once.

## Alternatives considered

- **viper** — feature-rich, but a large dependency tree and implicit behaviour
  that already caused a bug in this project.
- **Environment variables only** — no dependency, but a list of backends with
  weights is awkward to express.
- **Standard library only (JSON config)** — no dependency, but JSON has no
  comments, which matter for a hand-edited config file.

## Consequences

- One small, well-known dependency, justified here.
- Every environment variable is explicit and covered by tests; nothing is ignored silently.
- Adding a configurable field means updating the env mapping too; a test checks
  that every field has an env variable or is marked file-only.
