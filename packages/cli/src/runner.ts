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
  type DockerComposeStreamOptions,
  dockerComposeCapture,
  dockerComposeExecOrRun,
  dockerComposeStream,
  streamCommand,
} from './docker.js'
import type { ProjectContext } from './types.js'

// The commands that work inside a deployed image. Every other command, except
// those in SOURCE_COMMANDS below, needs the project's source, and anything it wrote there would be lost on the next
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

// Commands that write to the project's source. They run directly in an app that
// does not use Docker, and never in a deployed image, where the files they
// write would be lost on the next deploy.
const SOURCE_COMMANDS: readonly string[] = ['generate']

/** Whether the app here is a working copy, not a deployed one. */
function isWorkingCopy(env: NodeJS.ProcessEnv = process.env): boolean {
  return ['development', 'test'].includes(env.RAILS_ENV || 'development')
}

// Deprecated names that run one of the commands above.
const DIRECT_ALIASES = ['update']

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
    if (DIRECT_COMMANDS.includes(name) || DIRECT_ALIASES.includes(name)) return
    if (SOURCE_COMMANDS.includes(name) && isWorkingCopy()) return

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
    // Ctrl+C reaches the command too, and it decides what to do: a console
    // only interrupts the running line. Ignored here so the CLI does not exit
    // and take the command down with it.
    const ignoreSigint = () => {}
    process.on('SIGINT', ignoreSigint)
    try {
      await execa(file, args, { cwd: ctx.projectDir, env: options.env, stdio: 'inherit' })
    } catch (error) {
      throw notFoundHint(error, file, ctx.projectDir)
    } finally {
      process.off('SIGINT', ignoreSigint)
    }
    return
  }
  await dockerComposeExecOrRun(argv, ctx.projectDir, options)
}

/** Runs a backend command and returns its standard output. */
export async function captureBackend(ctx: ProjectContext, argv: string[]): Promise<string> {
  if (ctx.mode === 'direct') {
    const [file, ...args] = argv
    try {
      return (await execa(file, args, { cwd: ctx.projectDir })).stdout
    } catch (error) {
      throw notFoundHint(error, file, ctx.projectDir)
    }
  }
  return dockerComposeCapture(argv, ctx.projectDir)
}

/** Runs a backend command and hands its output to `onOutput` as it arrives. */
export async function streamBackend(
  ctx: ProjectContext,
  argv: string[],
  options: DockerComposeStreamOptions,
): Promise<void> {
  if (ctx.mode === 'direct') {
    const [file, ...args] = argv
    try {
      await streamCommand(file, args, ctx.projectDir, options.onOutput)
    } catch (error) {
      throw notFoundHint(error, file, ctx.projectDir)
    }
    return
  }
  await dockerComposeStream(argv, ctx.projectDir, options)
}

// A backend command starts with a path relative to the app, so a CLI run from
// another directory finds nothing to start. A command looked up on the path
// (`spree exec foo`) keeps its own error: changing directory would not help.
function notFoundHint(error: unknown, file: string, dir: string): unknown {
  if ((error as { code?: string }).code !== 'ENOENT' || !file.includes('/')) return error
  return new Error(`${file} was not found in ${dir}. Run spree from the app's directory.`, {
    cause: error,
  })
}
