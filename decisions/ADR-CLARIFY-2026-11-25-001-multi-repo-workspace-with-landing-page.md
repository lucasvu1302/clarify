---
id: ADR-CLARIFY-2026-11-25-001
status: accepted
date: 2026-11-25
decision-makers: [owner]
scope: ["AGENTS.md", "DECISIONS.md", "README.md", "docs/development.md", "docs/architecture.md", ".agents/mcp_config.json", ".agents/hooks/guard.py"]
supersedes: []
superseded-by:
refs: ["owner option cards 2026-11-25: multi-repo layout mirroring switchboard + Astro 7.4 & Remotion landing page", ADR-CLARIFY-2026-10-24-002, ADR-CLARIFY-2026-10-29-004, ADR-CLARIFY-2026-10-30-001]
---

# Clarify lives in a multi-repo workspace alongside an independent web landing page repository

## Rule

Keep the native macOS Swift repository in `app/` and the Astro marketing site in a separate Git repository `web/` under the `clarify` workspace root (`layout: multi`). `ADR-CLARIFY-2026-10-24-002` (zero third-party packages or external assets) continues to govern `app/` in full; npm dependencies exist solely inside `web/`, and `web/` markets only what `app/` actually measures and does.

## Context

On 2026-11-25 the owner decided to organize `~/WorkSpace/Personal/clarify` with the same multi-repo workspace layout used by `~/WorkSpace/Personal/switchboard`: one non-Git workspace directory holding `app/` (the existing Swift 6 repository) and `web/` (a new SEO-optimized bilingual landing page whose feature showcases play clips the app's own `make showcase-videos` renders). Keeping two independent Git repositories separates macOS app release tags, Swift-only IP rules, and Xcode build checks from web npm dependencies and container releases to GHCR.

## Decision

- `~/WorkSpace/Personal/clarify` is a multi-repo workspace (`layout: "multi"` in the workspace `.agent-kit/project.json`) with no `.git` at the workspace root.
- `app/` holds the existing Clarify macOS repository on `develop`, keeping its own `.git`, `Clarify.xcodeproj`, `ClarifyKit/`, `Makefile`, `AGENTS.md`, `CLAUDE.md`, `.agent-kit/` and guard intact (`ownsInstructions: true`). Relative links from `app/DECISIONS.md` to `lucasvu-labs` resolve two levels up (`../../lucasvu-labs/decisions/`).
- `web/` is an independent Git repository (`Astro 7.4 + React 19.3 Islands + Tailwind CSS 4.3 + Vitest`, served by a non-root `nginxinc/nginx-unprivileged` Docker image). Third-party web packages are confined strictly to `web/`; `app/` continues to follow `ADR-CLARIFY-2026-10-24-002` with zero external Swift packages or copied assets.
- Copy in `web/` is checked automatically against `ADR-CLARIFY-2026-10-29-004` and `ADR-CLARIFY-2026-10-30-001`: it never claims auto-emptying Trash, an always-on background daemon (the on-demand helper of ADR-CLARIFY-2026-11-30-001 is described as it ships), Mac App Store distribution, or cloud telemetry.

## Rejected alternatives

- Putting `web/` inside the Swift Git repository: mixes npm lockfiles and container workflows into the native macOS commit history and blurs `ADR-CLARIFY-2026-10-24-002`'s repository-wide rule.
- Next.js standalone server for `web/`: rejected by the owner in favor of Astro 7.4 static output + React Islands so static sections ship 0 KB JS and the production Nginx container uses minimal memory.

## Consequences

- `app/` keeps its full Git history, signing setup (`Config/Local.xcconfig`) and Swift verification gates (`make -C app check`).
- `web/` builds, tests and deploys independently as a versioned GHCR container without touching `app/`.

## Amendments

- 2026-11-30: `web/` dropped Remotion for the clips the app renders (owner-approved in SPEC-CLARIFY-2026-11-30-003), its image moved to `nginx-unprivileged`, and the helper clause follows ADR-CLARIFY-2026-11-30-001 (SPEC-CLARIFY-2026-11-30-001, GV10).

## Confirmation

`agk check .` at the workspace root, `make -C app check` inside `app/`, and `make -C web check` inside `web/`.
