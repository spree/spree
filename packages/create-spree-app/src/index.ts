import path from 'node:path'
import * as p from '@clack/prompts'
import { Command, Option } from 'commander'
import getPort, { portNumbers } from 'get-port'
import pc from 'picocolors'
import { DEFAULT_SPREE_PORT, PNPM_VERSION } from './constants.js'
import { runPrompts } from './prompts.js'
import { scaffold } from './scaffold.js'
import type { PackageManager } from './types.js'
import {
  cdTarget,
  detectPackageManager,
  isPnpmAvailable,
  isPnpmViaNpx,
  localCommand,
  localRunCommand,
  PNPM_INSTALL_COMMANDS,
  usePnpmViaNpx,
} from './utils.js'

const program = new Command()
  .name('create-spree-app')
  .description('Create a new Spree Commerce project')
  .argument('[directory]', 'project directory')
  .option('--no-dashboard', 'skip the admin dashboard (the built-in one stays at /dashboard)')
  // Defined before its negation so that passing neither leaves the value
  // undefined and the prompt asks.
  .option('--seller-dashboard', 'include the marketplace seller dashboard')
  .option('--no-seller-dashboard', 'skip the marketplace seller dashboard')
  .option('--no-storefront', 'skip Next.js storefront setup')
  .option('--agent-skills', 'install the Spree agent skills without asking')
  .option('--no-agent-skills', 'skip installing the Spree agent skills')
  .option('--docs-mcp', 'connect coding agents to the Spree docs MCP server without asking')
  .option('--no-docs-mcp', 'skip connecting coding agents to the Spree docs MCP server')
  // Deprecated: the dashboard is included by default. Hidden, kept so
  // existing scripts keep working.
  .addOption(new Option('--react-dashboard').hideHelp())
  .option('--no-start', 'do not start Docker services')
  .option('--port <number>', 'port for the Spree server', String(DEFAULT_SPREE_PORT))
  .option('--use-npm', 'use npm as package manager')
  .option('--use-yarn', 'use yarn as package manager')
  .option('--use-pnpm', 'use pnpm as package manager')
  .action(async (directory: string | undefined, flags: Record<string, unknown>) => {
    p.intro(pc.bold('Create Spree App'))

    let packageManager: PackageManager = await detectPackageManager()
    if (flags.useNpm) packageManager = 'npm'
    if (flags.useYarn) packageManager = 'yarn'
    if (flags.usePnpm) packageManager = 'pnpm'
    // No pnpm on this machine (Node.js 25+ ships no Corepack): run the pinned
    // release through npx rather than install anything behind the user's
    // back. Yarn scaffolds need it too, for the pnpm-pinned storefront.
    if (packageManager !== 'npm' && !(await isPnpmAvailable())) {
      usePnpmViaNpx()
      if (packageManager === 'pnpm') {
        p.log.info(
          `pnpm isn't installed — running pnpm ${PNPM_VERSION} through ${pc.cyan('npx')} for this setup. Nothing is installed globally.`,
        )
      }
    }

    try {
      const options = await runPrompts({
        directory,
        noStorefront: flags.storefront === false ? true : undefined,
        noSellerDashboard:
          flags.sellerDashboard === undefined ? undefined : flags.sellerDashboard === false,
        noDashboard: flags.dashboard === false,
        noAgentSkills: flags.agentSkills === undefined ? undefined : flags.agentSkills === false,
        noDocsMcp: flags.docsMcp === undefined ? undefined : flags.docsMcp === false,
        noStart: flags.start === false ? true : undefined,
        packageManager,
      })

      const preferred = Number(flags.port)
      const port = await getPort({ port: portNumbers(preferred, preferred + 100) })
      if (port !== preferred) {
        p.log.warn(`Port ${preferred} is in use, using port ${pc.bold(String(port))} instead.`)
      }

      // Mailpit publishes both ports on the host, so another Spree project or
      // any local mail catcher takes them. Compose fails on a bound port with
      // a raw daemon error minutes into the run — after the image pull — so
      // probe them here like the web port rather than letting that happen.
      const mailpitSmtpPort = await getPort({ port: portNumbers(1025, 1125) })
      const mailpitUiPort = await getPort({ port: portNumbers(8025, 8125) })
      for (const [label, preferredPort, resolved] of [
        ['Mailpit SMTP', 1025, mailpitSmtpPort],
        ['Mailpit UI', 8025, mailpitUiPort],
      ] as const) {
        if (resolved !== preferredPort) {
          p.log.warn(
            `${label} port ${preferredPort} is in use, using port ${pc.bold(String(resolved))} instead.`,
          )
        }
      }
      if (mailpitSmtpPort !== 1025 || mailpitUiPort !== 8025) {
        p.log.info(
          `Another program is using those ports, often an earlier Spree project's mail catcher. ${pc.cyan('docker ps')} lists running containers; ${pc.cyan('docker compose down')} in that project's folder frees the ports.`,
        )
      }

      const stopped = await scaffold({ ...options, port, mailpitSmtpPort, mailpitUiPort })

      if (stopped) {
        // Ctrl+C can land at any stage of setup: `run dev` finishes whatever
        // is left, and containers that already started keep running.
        const cdDir = cdTarget(path.resolve(options.directory))
        p.outro(
          [
            'Stopped. Next:',
            `  ${pc.cyan(`cd ${cdDir}`)}`,
            `  ${pc.cyan(`${localCommand(options.packageManager)} run dev`)}     ${pc.dim('# start the store, finishing setup if needed')}`,
            `  ${pc.cyan(`${localRunCommand(options.packageManager)} spree stop`)}  ${pc.dim('# stop containers that are still running')}`,
            ...pnpmInstallHint(),
          ].join('\n'),
        )
      } else {
        const hint = pnpmInstallHint()
        if (hint.length > 0) p.log.info(hint.join('\n').trim())
        p.outro('Happy selling!')
      }
    } catch (err) {
      if (err instanceof Error && err.message.includes('cancelled')) {
        p.cancel('Setup cancelled.')
        process.exit(0)
      }
      p.cancel(err instanceof Error ? err.message : 'An unexpected error occurred.')
      process.exit(1)
    }
  })

/**
 * After a run that borrowed pnpm from npx: one way to install it for good.
 * Suggested, never done for the user — the project works without it.
 */
function pnpmInstallHint(): string[] {
  if (!isPnpmViaNpx()) return []
  const [npx, curl] = PNPM_INSTALL_COMMANDS
  return [
    '',
    `pnpm isn't installed, so this project's commands run as ${pc.cyan(`npx pnpm@${PNPM_VERSION}`)}. To type ${pc.cyan('pnpm')} instead, install it once:`,
    `  ${pc.cyan(npx)}  ${pc.dim('# needs Node.js 22.13+ to run the installer')}`,
    `  ${pc.cyan(curl)}`,
  ]
}

program.parse()
