# CLAUDE.md

Guidance for Claude Code when working in this repository.

## Project

go-load-balancer is an HTTP (L7) load balancer written in Go, built from scratch
to learn and demonstrate how a professional load balancer works, senior-level
engineering practice, and Go internals.

The design document is the source of truth: `docs/design.md`.
Read its goals, non-goals and learning map before proposing features.
If a feature is listed as a non-goal, say so instead of building it.

## How to work with the author

The author is learning. Every change should teach something.

- Explain in short, plain sentences, like a teacher. No jargon without a one-line explanation.
- After writing code, explain what each part does and **why** it was done that way.
- When there is a trade-off, give a recommendation and the reason, not a long list of options.
- Prefer measuring over claiming: back performance statements with a benchmark or profile.
- The author writes some of the code to learn the syntax. For small, self-contained parts
  (handlers, small structs, table-driven tests), create the stub and a failing test, then
  show the code to type with a line-by-line explanation. Claude writes the tricky parts
  (concurrency, shutdown) the first time; the author writes similar ones later.

## Workflow

- **Every change goes through its own pull request.** Never commit directly to `main`.
  1. Create a branch from an up-to-date `main`: `<type>/<short-description>`,
     for example `feat/reverse-proxy` or `docs/requirements`.
  2. Keep the change small and focused on one thing.
  3. Push the branch and open a PR with `gh pr create`.
     The PR description explains what changed, why, and how it was tested.
- **Commits** follow Conventional Commits: `feat:`, `fix:`, `docs:`, `test:`, `refactor:`, `chore:`.
- **Authorship:** the author is the only contributor. Do not add `Co-Authored-By`
  trailers or "Generated with Claude Code" lines to commits or PRs.
- Never force-push or rewrite published history without asking first.
- Before opening a PR: `make check` must pass (vet, lint, race tests, vulnerability scan, tidy check).
  CI runs the same targets and must be green before merging.

## Claude Code setup

- **Hook** `.claude/hooks/protect-main.sh` blocks `git commit` on `main` and any `git push` to `main`.
  GitHub branch protection enforces the same rule on the server.
- **Subagent** `go-reviewer` (`.claude/agents/go-reviewer.md`) reviews a PR or branch on request.
  It is read-only and reports findings in the terminal; nothing is posted automatically.

## Code conventions

- Standard Go layout: programs in `cmd/<name>/`, private packages in `internal/`.
- `main()` stays tiny and calls `run() error`; only `main` calls `os.Exit`.
- Tests use the standard `testing` package, table-driven where it fits.
- Record significant decisions as ADRs in `docs/adr/` (context, decision, consequences).
- Few comments. Clear names come first.
  - Doc comments: one short line on every package and every exported name,
    starting with the name (`// NewHandler returns ...`). The linter enforces this.
  - Inside code and on private names: comment only a *why* the code cannot say
    on its own (a trade-off, a non-obvious rule, a link to a requirement).
  - Never comment what the code already says. The same applies to config files,
    Makefiles and workflows.

## Engineering principles

Every change follows these. When a review finds one broken, name the principle.

- **Package by responsibility.** Each package in `internal/` owns one job
  (`proxy`, `health`, `pool`). No `utils`, `common`, `helpers` or `models` packages.
- **Single responsibility.** Short functions that do one thing. Names say *what*, comments say *why*.
- **Small interfaces, defined where they are used.** Accept interfaces, return concrete types.
- **No global state.** Pass dependencies (logger, config, clock) in through constructors,
  so every part can be tested on its own.
- **`context.Context` comes first** in any function that blocks or does I/O. Never store it in a struct.
- **Errors are values.** Return them, wrap them with context (`fmt.Errorf("dial backend: %w", err)`),
  and handle each one once: log it or return it, not both. No `panic` for expected failures.
- **Every goroutine has an owner and a way to stop.** No goroutine outlives the function that started it.
- **DRY with judgement.** Extract shared code on the third repeat (rule of three).
  A little copying is better than the wrong abstraction.
- **KISS and YAGNI.** Build what the current milestone needs, nothing more.
- **Tests live next to the code** (`x_test.go`). Prefer testing the public API from `package x_test`.
