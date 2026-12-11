// Where a backend command runs. On a developer's machine it goes through the
// project's Docker Compose stack; inside an image that sets
// SPREE_CLI_RUNNER=direct it runs here, in the working directory.
// See docs/plans/6.1-cli-inside-the-container.md.

import type { Command } from 'commander'
import { execa } from 'execa'
import pc from 'picocolors'
import { isDirectMode } from './context.js'
import {
  type DockerComposeExecOrRunOptions,
  dockerComposeCapture,
  dockerComposeExecOrRun,
} from './docker.js'
import type { ProjectContext } from './types.js'

// The commands that work inside a deployed image. Every other command needs
// the project's source, and anything it wrote there would be lost on the next
// deploy. A new command is left out unless it belongs on production.
export const DIRECT_COMMANDS: readonly string[] = [
  'migrate',
  'migrate:status',
  'migrate:rollback',
  'task',
  'upgrade',
  'console',
  'seed',
  'exec',
]

/** The top-level command name, e.g. `api` for `spree api endpoints`. */
function topLevelName(command: Command): string {
  let current = command
  while (current.parent?.parent) current = current.parent
  return current.name()
}

/**
 * Stops a command that does not work in direct mode before its action runs.
 * Help and `--version` never reach an action, so they keep working.
 */
export function refuseOutsideDirectCommands(program: Command): void {
  program.hook('preAction', (_program, actionCommand) => {
    if (!isDirectMode()) return
    const name = topLevelName(actionCommand)
    if (DIRECT_COMMANDS.includes(name)) return

    console.error(
      `${pc.red('Error:')} spree ${name} needs the project's source. Run it on your machine.`,
    )
    process.exit(1)
  })
}

/**
 * Runs a backend command with its output on the terminal: in the app's
 * container through Docker Compose, or here in direct mode.
 */
export async function runBackend(
  ctx: ProjectContext,
  argv: string[],
  options: DockerComposeExecOrRunOptions = {},
): Promise<void> {
  if (ctx.mode === 'direct') {
    const [file, ...args] = argv
    await execa(file, args, { cwd: ctx.projectDir, env: options.env, stdio: 'inherit' })
    return
  }
  await dockerComposeExecOrRun(argv, ctx.projectDir, options)
}

/** Runs a backend command and returns its standard output. */
export async function captureBackend(ctx: ProjectContext, argv: string[]): Promise<string> {
  if (ctx.mode === 'direct') {
    const [file, ...args] = argv
    return (await execa(file, args, { cwd: ctx.projectDir })).stdout
  }
  return dockerComposeCapture(argv, ctx.projectDir)
}
