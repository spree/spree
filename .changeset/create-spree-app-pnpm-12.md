---
"create-spree-app": minor
---

New projects pin pnpm 12 (`packageManager: "pnpm@12.26.0+sha512.…"`, with the tarball hash Corepack verifies), and pnpm no longer has to be installed to get a pnpm project:

- pnpm is now the default package manager whenever the command isn't run by Yarn. If `pnpm` is installed, or it started the command, the scaffold uses it, and any recent pnpm switches itself to the pinned release.
- If pnpm isn't installed (Node.js 25 and newer ship no Corepack), the scaffold runs the pinned release as `npx pnpm@12.26.0` instead of falling back to npm. Nothing is installed globally and PATH isn't changed. The next steps it prints use the same command, and at the end it suggests one way to install pnpm for good (`npx get-pnpm`, or the standalone `curl -fsSL https://get.pnpm.io/install.sh | sh -`).
- The generated README lists pnpm as an optional prerequisite and gives the `npx pnpm@<version>` fallback, so the project also works for teammates who don't have pnpm.

`--use-npm` still creates an npm project.
