/**
 * `pnpm-workspace.yaml` for the root of a pnpm project. The root is not a
 * workspace: each app under `apps/` installs on its own and carries its own
 * file. This one holds the root's install policy.
 */
// @spree/cli writes the same file when `spree upgrade` moves an older
// project to pnpm 12 (ROOT_WORKSPACE in src/commands/upgrade.ts).
export function rootPnpmWorkspaceContent(): string {
  return `# The project root is a single package, not a workspace: each app under
# apps/ installs on its own. The empty list also stops pnpm from adopting a
# workspace in a parent directory.
packages: []

# pnpm waits a day before it installs a newly published version. Spree's own
# releases are exempt, so \`spree upgrade\` on the day of a Spree release can
# move @spree/cli and @spree/docs with the server.
minimumReleaseAgeExclude:
  - '@spree/*'
`
}
