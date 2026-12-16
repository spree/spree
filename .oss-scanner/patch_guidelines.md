# How we would like patches made

## Size and scope of a fix

- Fix the cause, not the reported request. When a missing check is in a shared concern, base controller, policy, model or workflow, fix it there, so every caller is covered.
- Keep the patch small. No refactoring, no renames, no reformatting of lines the fix does not need.
- Logic belongs in models, concerns and workflows, not in controllers or serializers.
- Scope lookups through the store (`current_store.<association>.find_by_param!(id)`), which turns a foreign id into a 404. Do not add a check after an unscoped lookup.
- Never edit a migration that has shipped. A schema change is a new migration that runs on PostgreSQL, MySQL and SQLite.
- The Store, Admin and Seller APIs are stable contracts. When a fix must change a request or a response, say so at the top of the patch description.
- Read `AGENTS.md`, `spree/AGENTS.md` and `packages/AGENTS.md`. Their rules apply to patches.

## Code style

- Ruby passes RuboCop with `spree/.rubocop.yml` (`scripts/lint/rubocop <files>`). Never add `rubocop:disable`.
- TypeScript passes Biome (`pnpm lint`).
- Comment only what is not obvious: one or two lines on why the check exists. Do not describe the vulnerability or the attack in code comments.

## Tests

- Every fix comes with a regression spec that fails without it.
- Put it in the nearest existing spec file: API behaviour under `spree/api/spec/controllers` or `spree/api/spec/requests`, model and workflow behaviour under `spree/core/spec`. Use the existing factories.
- Cover the neighbours too: when one endpoint missed a store or ownership check, test the sibling endpoints that share the code.
- Name examples by behaviour ("returns 404 for another store's order"), not by the vulnerability.
- TypeScript fixes come with a Vitest test that the package's `test` script runs. The location differs by package: under `tests/` in some (`packages/cli`, `packages/sdk`), next to the code under `src/` in others (`packages/dashboard`). The `include` and `exclude` in the package's Vitest config decide, and a package that sets neither uses Vitest's defaults. `packages/sdk` keeps `tests/integration/` out of `pnpm test`, and `pnpm test:integration` runs them. That command seeds the `spree/api` test app and starts its own Rails server on port 3010, so run `spree-services-start` first and keep that port free: the suite uses whatever server already answers there. Run the package's `test` script and check that the new test appears in its output.
- We require a Playwright spec for every change a merchant or seller can see. The scan image has no browser, so do not write one. Say at the top of the patch description when the fix changes visible behaviour, and we add the spec.

## Branch and commit message

- Against `main`. We backport to supported release branches ourselves.
- One commit, made with `git format-patch`. We handle security fixes privately, so the patch must be ready to apply as it is.
- Subject starts with `Fix: ` and says in plain words what was wrong, as a merchant would see it: "Fix: A guest could read another customer's order". Body of three or four sentences on what changed and why.
- No co-author or "generated with" trailers.
- A change to a TypeScript package adds one changeset per package in `.changeset/`.
