import { describe, expect, it } from 'vitest'
import { PNPM_VERSION, SPREE_PACKAGES_RANGE } from '../src/constants'
import { agentsMdContent } from '../src/templates/agents-md'
import { dependabotContent } from '../src/templates/dependabot'
import { envContent, storefrontEnvContent } from '../src/templates/env'
import { gitignoreContent } from '../src/templates/gitignore'
import { rootPackageJsonContent } from '../src/templates/package-json'
import { rootPnpmWorkspaceContent } from '../src/templates/pnpm-workspace'
import { readmeContent } from '../src/templates/readme'

const keys = {
  primaryKey: 'pk-value',
  deterministicKey: 'dk-value',
  keyDerivationSalt: 'salt-value',
}

describe('envContent', () => {
  it('includes the Active Record encryption keys', () => {
    const content = envContent('any', 3000, 1025, 8025, keys)
    expect(content).toContain('ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY=pk-value\n')
    expect(content).toContain('ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY=dk-value\n')
    expect(content).toContain('ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT=salt-value\n')
  })

  it('includes the provided secret key', () => {
    const content = envContent('my-secret-123', 3000, 1025, 8025, keys)
    expect(content).toContain('SECRET_KEY_BASE=my-secret-123')
  })

  it('includes SPREE_PORT', () => {
    const content = envContent('any', 3000, 1025, 8025, keys)
    expect(content).toContain('SPREE_PORT=3000')
  })

  it('uses custom port value', () => {
    const content = envContent('any', 4567, 1025, 8025, keys)
    expect(content).toContain('SPREE_PORT=4567')
  })

  // Mailpit publishes both ports on the host, so a second Spree project or any
  // local mail catcher takes them. The scaffold probes them and writes the
  // result, so compose never falls back to a default nobody checked was free.
  it('pins the probed Mailpit ports', () => {
    const content = envContent('any', 3000, 1026, 8026, keys)

    expect(content).toContain('MAILPIT_SMTP_PORT=1026')
    expect(content).toContain('MAILPIT_UI_PORT=8026')
  })
})

describe('storefrontEnvContent', () => {
  it('includes the key placeholder first-run setup replaces', () => {
    const content = storefrontEnvContent(3000)
    expect(content).toContain('SPREE_PUBLISHABLE_KEY=pk_REPLACE_ME_AFTER_DOCKER_START')
  })

  it('includes API URL with given port', () => {
    const content = storefrontEnvContent(3000)
    expect(content).toContain('SPREE_API_URL=http://localhost:3000')
  })

  it('uses custom port in API URL', () => {
    const content = storefrontEnvContent(4567)
    expect(content).toContain('SPREE_API_URL=http://localhost:4567')
  })

  it('omits the wholesale portal by default', () => {
    const content = storefrontEnvContent(3000)
    expect(content).not.toContain('SPREE_WHOLESALE_CHANNEL')
  })
})

describe('rootPackageJsonContent', () => {
  it('returns valid JSON', () => {
    const content = rootPackageJsonContent('my-store')
    expect(() => JSON.parse(content)).not.toThrow()
  })

  it('sets the project name', () => {
    const pkg = JSON.parse(rootPackageJsonContent('my-store'))
    expect(pkg.name).toBe('my-store')
  })

  it('SPREE_CLI_VERSION overrides the @spree/cli spec (unreleased-CLI testing)', () => {
    process.env.SPREE_CLI_VERSION = 'file:/tmp/spree-cli-local.tgz'
    try {
      const pkg = JSON.parse(rootPackageJsonContent('my-store'))
      expect(pkg.dependencies['@spree/cli']).toBe('file:/tmp/spree-cli-local.tgz')
    } finally {
      delete process.env.SPREE_CLI_VERSION
    }
    const pkg = JSON.parse(rootPackageJsonContent('my-store'))
    // The floor must admit every CLI capability the scaffold calls — running
    // a project on the Spree base image and `spree docs` landed in 3.9.
    expect(pkg.dependencies['@spree/cli']).toBe('^3.9.0')
  })

  it('SPREE_DOCS_VERSION overrides the @spree/docs spec (unpublished-docs testing)', () => {
    process.env.SPREE_DOCS_VERSION = 'file:/tmp/spree-docs-local.tgz'
    try {
      const pkg = JSON.parse(rootPackageJsonContent('my-store'))
      expect(pkg.dependencies['@spree/docs']).toBe('file:/tmp/spree-docs-local.tgz')
    } finally {
      delete process.env.SPREE_DOCS_VERSION
    }
  })

  // Agents read the local docs as the truth for this project, so they must
  // describe the Spree the server runs, not whatever npm published last.
  it('declares @spree/docs on the Spree major, like the dashboard packages', () => {
    const pkg = JSON.parse(rootPackageJsonContent('my-store'))
    expect(pkg.dependencies['@spree/docs']).toBe(SPREE_PACKAGES_RANGE)
    expect(SPREE_PACKAGES_RANGE).toMatch(/^\^\d+\.0\.0-0$/)
  })

  it('includes convenience scripts using spree cli', () => {
    const pkg = JSON.parse(rootPackageJsonContent('my-store'))
    expect(pkg.scripts.dev).toBe('spree dev')
    expect(pkg.scripts.upgrade).toBe('spree upgrade')
    expect(pkg.scripts.eject).toBe('spree eject')
    expect(pkg.scripts.logs).toBe('spree logs')
    expect(pkg.scripts.console).toBe('spree console')
    expect(pkg.scripts.down).toContain('docker compose')
  })

  it('exposes the Admin API command groups as scripts', () => {
    const pkg = JSON.parse(rootPackageJsonContent('my-store'))
    expect(pkg.scripts.api).toBe('spree api')
    expect(pkg.scripts.auth).toBe('spree auth')
    expect(pkg.scripts['api-key']).toBe('spree api-key')
  })

  it('includes @spree/cli as a dependency', () => {
    const pkg = JSON.parse(rootPackageJsonContent('my-store'))
    expect(pkg.dependencies['@spree/cli']).toBeDefined()
  })

  it('is marked private', () => {
    const pkg = JSON.parse(rootPackageJsonContent('my-store'))
    expect(pkg.private).toBe(true)
  })

  it('pins pnpm via packageManager for pnpm scaffolds, with the tarball hash', () => {
    const pkg = JSON.parse(rootPackageJsonContent('my-store', 'pnpm'))
    expect(pkg.packageManager).toMatch(/^pnpm@\d+\.\d+\.\d+\+sha512\.[0-9a-f]{128}$/)
    expect(pkg.packageManager).toBe(`pnpm@${PNPM_VERSION}+${pkg.packageManager.split('+')[1]}`)
  })

  it('omits packageManager for npm and yarn scaffolds', () => {
    for (const pm of ['npm', 'yarn'] as const) {
      const pkg = JSON.parse(rootPackageJsonContent('my-store', pm))
      expect(pkg.packageManager).toBeUndefined()
    }
  })
})

describe('agentsMdContent npx fallback', () => {
  it('tells agents to use npx pnpm@<pin> when pnpm is missing, on pnpm scaffolds only', () => {
    expect(agentsMdContent(true, true, 'pnpm')).toContain(
      `npx pnpm@${PNPM_VERSION} spree <command>`,
    )
    expect(agentsMdContent(true, true, 'npm')).not.toContain('npx pnpm@')
  })
})

describe('readmeContent', () => {
  it('includes the project name as heading', () => {
    const content = readmeContent('my-store', true, 3000)
    expect(content).toContain('# my-store')
  })

  // No dummy credentials are seeded any more — the admin account is created
  // during first run, so the README points there instead of printing a
  // well-known email and password.
  it('points at first-run setup instead of printing credentials', () => {
    const content = readmeContent('my-store', true, 3000, true)
    expect(content).toContain('setup link where you create the admin account')
    expect(content).not.toContain('spree@example.com')
    expect(content).not.toContain('spree123')
  })

  it('includes storefront section', () => {
    const content = readmeContent('my-store', true, 3000)
    expect(content).toContain('storefront')
    expect(content).toContain('pnpm run dev')
  })

  it('includes eject instructions', () => {
    const content = readmeContent('my-store', true, 3000)
    expect(content).toContain('spree eject')
    expect(content).toContain('server/')
  })

  it('uses spree cli commands', () => {
    const content = readmeContent('my-store', true, 3000)
    expect(content).toContain('`spree dev`')
    expect(content).toContain('`spree stop`')
    expect(content).toContain('`spree eject`')
    expect(content).toContain('`spree logs`')
    expect(content).toContain('`spree console`')
    expect(content).toContain('`spree upgrade`')
    expect(content).toContain('`spree user create`')
    expect(content).toContain('`spree api-key create`')
  })

  it('uses custom port in URLs', () => {
    const content = readmeContent('my-store', true, 4567)
    expect(content).toContain('http://localhost:4567/api/v3/store')
  })

  it('documents the Admin API and how to run the CLI directly', () => {
    const content = readmeContent('my-store', true, 3000)
    expect(content).toContain('### Admin API')
    expect(content).toContain('pnpm spree api get products')
    expect(content).toContain('.spree/credentials.json')
    expect(content).toContain('pnpm add -g @spree/cli')
  })

  it('renders commands for the chosen package manager', () => {
    const content = readmeContent('my-store', true, 3000, true, 'pnpm')
    expect(content).toContain('pnpm spree dev')
    expect(content).toContain('pnpm run dev')
    expect(content).toContain('pnpm add -g @spree/cli')
    // npx appears only in the no-pnpm prerequisite, never as the runner.
    expect(content).not.toMatch(/npx (?!pnpm@|get-pnpm)/)
    expect(content).not.toMatch(/\bnpm /)
  })

  it('names the npx fallback for the pinned pnpm, for machines without pnpm', () => {
    const content = readmeContent('my-store', true, 3000, true, 'pnpm')
    expect(content).toContain(`npx pnpm@${PNPM_VERSION} spree dev`)
    expect(content).toContain('npx get-pnpm')
    expect(content).toContain('curl -fsSL https://get.pnpm.io/install.sh | sh -')
  })

  it('leaves the pnpm prerequisite out of npm and yarn scaffolds', () => {
    expect(readmeContent('my-store', true, 3000, true, 'npm')).not.toContain('pnpm')
    expect(readmeContent('my-store', false, 3000, true, 'yarn')).not.toContain('npx pnpm@')
  })

  it('renders storefront commands with pnpm on yarn scaffolds (pnpm-pinned template)', () => {
    const content = readmeContent('my-store', true, 3000, true, 'yarn')
    expect(content).toContain('cd apps/storefront\npnpm run dev')
    expect(content).toContain('cd apps/dashboard\nyarn run dev')
    // The storefront was installed with npx pnpm if pnpm was missing; say how to run it.
    expect(content).toContain(`npx pnpm@${PNPM_VERSION} run dev`)
    expect(content).toContain('npx get-pnpm')
    expect(content).toContain('for the storefront only')
    expect(content).toContain('yarn spree dev')
  })

  it('includes the Admin Dashboard section when included', () => {
    const content = readmeContent('my-store', true, 3000, true)
    expect(content).toContain('### The Admin Dashboard')
    expect(content).toContain('http://localhost:5173')
    expect(content).not.toMatch(/classic admin/i)
    expect(content).not.toContain('localhost:3000/admin')
    expect(content).toContain('Seller Panel')
    expect(content).toContain('docs/developer/dashboard')
  })

  it('points at the built-in dashboard when apps/dashboard was skipped', () => {
    const content = readmeContent('my-store', true, 3000)
    expect(content).not.toContain('### The Admin Dashboard')
    expect(content).toContain('http://localhost:3000/dashboard')
  })
})

describe('agentsMdContent', () => {
  // A bare image name resolves to Docker Hub, where Spree owns no namespace.
  it('names the only registry Spree images are published to', () => {
    const content = agentsMdContent(true)
    expect(content).toContain('ghcr.io/spree/spree-base')
    expect(content).toContain('Nothing on Docker Hub is official')
  })

  it('lists apps/dashboard when the dashboard is included', () => {
    const content = agentsMdContent(true, true)
    expect(content).toContain('`apps/dashboard/`')
    // Each app carries its own instructions; the root file points at them.
    expect(content).toContain('server/AGENTS.md')
    expect(content).toContain('apps/dashboard/AGENTS.md')
    expect(content).toContain('apps/seller-dashboard/AGENTS.md')
  })

  // AGENTS.md is the only instruction file an app carries.
  it('points at the storefront AGENTS.md when the storefront is included', () => {
    expect(agentsMdContent(true)).toContain('apps/storefront/AGENTS.md')
    expect(agentsMdContent(true, true)).not.toContain('CLAUDE.md')
    expect(agentsMdContent(false)).not.toContain('apps/storefront')
  })

  it('renders CLI commands for the chosen package manager', () => {
    const content = agentsMdContent(true, true, 'pnpm')
    expect(content).toContain('pnpm spree dev')
    expect(content).toContain('pnpm spree api get products')
    expect(content).not.toContain('npx spree')
  })

  // Agents must drive the stack through the CLI, never through Rails
  // binaries or the root package.json shortcuts.
  it('forbids running Rails commands directly', () => {
    const content = agentsMdContent(false)
    expect(content).toContain('Never run `bin/rails`')
    expect(content).toContain("Don't use the `package.json` scripts")
  })

  it('omits apps/dashboard by default', () => {
    expect(agentsMdContent(true)).not.toContain('apps/dashboard')
  })

  it('omits the seller panel when it was not installed', () => {
    const content = agentsMdContent(true, true, 'pnpm', false)
    expect(content).toContain('apps/dashboard/AGENTS.md')
    expect(content).not.toContain('apps/seller-dashboard')
  })
  // The CLI warns on these, so agents following the file would hit warnings.
  it('recommends no deprecated CLI commands', () => {
    const content = agentsMdContent(true, true, 'pnpm')
    for (const command of ['rspec', 'routes', 'rails', 'rake', 'bundle']) {
      expect(content).not.toContain(`pnpm spree ${command}`)
    }
    expect(content).toContain('pnpm spree test [path]')
    expect(content).toContain('pnpm spree task <task>')
    expect(content).toContain('pnpm spree exec bin/rails <args>')
    expect(content).toContain('pnpm spree api endpoints')
  })

  it('points agents at the version-matched local docs and skills', () => {
    const content = agentsMdContent(true, true, 'pnpm')
    expect(content).toContain('node_modules/@spree/docs/dist/')
    expect(content).toContain('`pnpm spree docs <words>` searches the Markdown pages')
    expect(content).toContain('`pnpm spree api schema "POST /orders"`')
    expect(content).toContain('for the Spree version this project runs')
    expect(content).not.toMatch(/if `@spree\/docs` is installed/i)
    expect(content).toContain('check `pnpm spree info` first')
    expect(content).toContain("differs from the server's Spree version, the running server wins")
    expect(content).toContain(
      'read the\nversion from `pnpm spree exec bundle list` (the `spree_core` line)',
    )
    expect(content).toContain('`skills-lock.json` records; `pnpm spree upgrade` moves them')
  })
})

describe('rootPnpmWorkspaceContent', () => {
  const content = rootPnpmWorkspaceContent()

  // Without it a project created on the day of a Spree release cannot install
  // the CLI it requires: pnpm skips versions published within the last day.
  it("exempts Spree's own packages from pnpm's release-age wait", () => {
    expect(content).toContain("minimumReleaseAgeExclude:\n  - '@spree/*'")
  })

  it('declares no workspace packages, so each app installs on its own', () => {
    expect(content).toContain('packages: []')
  })
})

describe('gitignoreContent', () => {
  const content = gitignoreContent()

  it('ignores node_modules', () => {
    expect(content).toContain('node_modules')
  })

  it('ignores .env', () => {
    expect(content).toContain('.env')
  })
})

describe('dependabotContent', () => {
  it('covers the root wrapper, server gems, and CI', () => {
    const content = dependabotContent(false)
    expect(content).toContain('version: 2')
    expect(content).toContain('package-ecosystem: npm\n    directory: "/"')
    expect(content).toContain('package-ecosystem: bundler\n    directory: "/server"')
    expect(content).toContain('package-ecosystem: github-actions')
  })

  it('does not add docker ecosystems', () => {
    expect(dependabotContent(false)).not.toContain('package-ecosystem: docker')
    expect(dependabotContent(true)).not.toContain('package-ecosystem: docker')
  })

  it('omits the storefront ecosystem when there is no storefront', () => {
    const content = dependabotContent(false)
    expect(content).not.toContain('/apps/storefront')
  })

  it('adds the storefront npm ecosystem when the storefront is included', () => {
    const content = dependabotContent(true)
    expect(content).toContain('package-ecosystem: npm\n    directory: "/apps/storefront"')
  })

  it('adds the dashboard npm ecosystem when the dashboard is included', () => {
    const content = dependabotContent(true, true)
    expect(content).toContain('package-ecosystem: npm\n    directory: "/apps/dashboard"')
    expect(content).toContain('dashboard-security:')
  })

  it('adds the seller panel npm ecosystem only when it was installed', () => {
    expect(dependabotContent(true, true, true)).toContain(
      'package-ecosystem: npm\n    directory: "/apps/seller-dashboard"',
    )
    expect(dependabotContent(true, true)).not.toContain('/apps/seller-dashboard')
  })

  it('keeps majors out of the grouped version PRs for both dashboards', () => {
    const content = dependabotContent(true, true, true)
    // Admin Dashboard and Seller Panel only; root, server, actions and storefront stay as-is.
    expect(content.match(/update-types:\n {10}- minor\n {10}- patch/g)).toHaveLength(2)
    expect(content.match(/dependency-name: "@types\/node"/g)).toHaveLength(2)
    expect(content).toContain(
      'dashboard-version:\n        applies-to: version-updates\n        update-types:',
    )
    expect(content).toContain(
      'seller-dashboard-version:\n        applies-to: version-updates\n        update-types:',
    )
  })

  it('leaves majors grouped when there are no dashboards', () => {
    const content = dependabotContent(true)
    expect(content).not.toContain('update-types:')
    expect(content).not.toContain('ignore:')
  })

  it('omits the dashboard ecosystem by default', () => {
    expect(dependabotContent(true)).not.toContain('/apps/dashboard')
  })

  it('groups security and version updates separately for each ecosystem', () => {
    const content = dependabotContent(true)
    // Each ecosystem gets a security group and a version group.
    expect(content).toContain('applies-to: security-updates')
    expect(content).toContain('applies-to: version-updates')
    // One security + one version group per ecosystem (4 ecosystems → 4 each).
    expect(content.match(/applies-to: security-updates/g)).toHaveLength(4)
    expect(content.match(/applies-to: version-updates/g)).toHaveLength(4)
    // Group names are unique per ecosystem.
    expect(content).toContain('root-security:')
    expect(content).toContain('server-version:')
    expect(content).toContain('storefront-security:')
  })
})
