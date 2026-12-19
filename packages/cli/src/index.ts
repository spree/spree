import os from 'node:os'
import { Command } from 'commander'
import pc from 'picocolors'
import { registerAddCommand } from './commands/add.js'
import { registerApiCommand } from './commands/api.js'
import { registerApiKeyCommand } from './commands/api-key.js'
import { registerAuthCommand } from './commands/auth.js'
import { registerBuildCommand } from './commands/build.js'
import { registerBundleCommand } from './commands/bundle.js'
import { registerCompletionCommand } from './commands/completion.js'
import { registerConsoleCommand } from './commands/console.js'
import { registerDbCommand } from './commands/db.js'
import { registerDevCommand } from './commands/dev.js'
import { registerDocsCommand } from './commands/docs.js'
import { registerEjectCommand } from './commands/eject.js'
import { registerEncryptionCommand } from './commands/encryption.js'
import { registerExecCommand } from './commands/exec.js'
import { registerFiltersCommand } from './commands/filters.js'
import { registerGenerateCommand } from './commands/generate.js'
import { registerInfoCommand } from './commands/info.js'
import { registerInitCommand } from './commands/init.js'
import { registerLogsCommand } from './commands/logs.js'
import { registerMigrateCommand } from './commands/migrate.js'
import { registerOpenCommand } from './commands/open.js'
import { registerPluginCommand } from './commands/plugin.js'
import { registerRailsCommand } from './commands/rails.js'
import { registerRakeCommand } from './commands/rake.js'
import { registerRestartCommand } from './commands/restart.js'
import { registerRoutesCommand } from './commands/routes.js'
import { registerSampleDataCommand } from './commands/sample-data.js'
import { registerSdkCommand } from './commands/sdk.js'
import { registerSeedCommand } from './commands/seed.js'
import { registerShellCommand } from './commands/shell.js'
import { registerStopCommand } from './commands/stop.js'
import { registerTaskCommand } from './commands/task.js'
import { registerTestCommand } from './commands/test.js'
import { registerUpgradeCommand } from './commands/upgrade.js'
import { registerUserCommand } from './commands/user.js'
import { refuseOutsideDirectCommands } from './runner.js'
import { VERSION } from './version.js'

const program = new Command()
  .name('spree')
  .description('CLI for managing Spree Commerce projects')
  .version(VERSION)
  // Required by passThroughOptions on subcommands (exec/task/test/generate)
  // so flags like `ls -la` or `spree test --fail-fast` reach the inner command
  // instead of being parsed as options of the spree subcommand.
  .enablePositionalOptions()
  // "did you mean …" on an unknown command/option (on by default; explicit so
  // it isn't lost in a future refactor) + a nudge toward help on error.
  .showSuggestionAfterError(true)
  .showHelpAfterError('(run `spree --help` for usage)')
  // Must be set BEFORE registering subcommands — commander copies the exit
  // callback to each subcommand at `.command()` creation time, so a later call
  // would leave subcommands (e.g. `api endpoints --format`) on the default
  // handler. Commander invokes this then calls process.exit with the error's
  // code, so we exit directly: 0 for help/version, 2 for usage errors,
  // matching the rest of the `spree api` surface. The message is already printed.
  .exitOverride((err) => {
    // Help (`spree api` with no subcommand, `--help`) and `--version` are
    // successful exits, not errors. Everything else reaching here is a usage
    // error → 2.
    if (err.code.startsWith('commander.help') || err.code === 'commander.version') {
      process.exit(0)
    }
    process.exit(2)
  })

// Inside an image only the operations commands run (SPREE_CLI_RUNNER=direct).
refuseOutsideDirectCommands(program)

// Lifecycle / setup
registerInitCommand(program)
registerAddCommand(program)
registerDevCommand(program)
registerStopCommand(program)
registerRestartCommand(program)
registerLogsCommand(program)
registerInfoCommand(program)
registerEjectCommand(program)
registerBuildCommand(program)

// Dev workflow
registerGenerateCommand(program)
registerMigrateCommand(program)
registerDbCommand(program)
registerUpgradeCommand(program)

// Run things inside the container
registerExecCommand(program)
registerTaskCommand(program)
registerTestCommand(program)
registerConsoleCommand(program)
registerShellCommand(program)

// Deprecated Rails-named commands (docs/plans/6.0-backend-agnostic-cli.md)
registerRailsCommand(program)
registerRakeCommand(program)
registerBundleCommand(program)
registerRoutesCommand(program)

// Spree-specific helpers
registerUserCommand(program)
registerApiKeyCommand(program)
registerEncryptionCommand(program)
registerOpenCommand(program)
registerSeedCommand(program)
registerSampleDataCommand(program)
registerFiltersCommand(program)
registerSdkCommand(program)
registerPluginCommand(program)
registerDocsCommand(program)

// Admin API access (works against any Spree 5.5+ instance, not just local projects)
registerApiCommand(program)
registerAuthCommand(program)
registerCompletionCommand(program)

async function main() {
  try {
    await program.parseAsync()
  } catch (err) {
    if (
      err instanceof Error &&
      'code' in err &&
      (err.code === 'commander.helpDisplayed' || err.code === 'commander.version')
    ) {
      process.exit(0)
    }

    if (err instanceof Error && 'code' in err && String(err.code).startsWith('commander.')) {
      process.exit(2)
    }

    // CredentialError carries no special code; it's a configuration problem (2).
    // A command that ran and failed passes on its own exit code, and one a
    // signal stopped exits as a shell reports it (128 + the signal number), so
    // a script calling `spree exec` can tell why.
    const { exitCode: commandExitCode, signal } = (err ?? {}) as {
      exitCode?: unknown
      signal?: unknown
    }
    const signalNumber =
      typeof signal === 'string' ? os.constants.signals[signal as NodeJS.Signals] : undefined
    const exitCode =
      err instanceof Error && err.constructor.name === 'CredentialError'
        ? 2
        : typeof commandExitCode === 'number' && commandExitCode > 0
          ? commandExitCode
          : signalNumber
            ? 128 + signalNumber
            : 1
    const message = err instanceof Error ? err.message : 'An unexpected error occurred.'
    console.error(`\n${pc.red('Error:')} ${message}\n`)
    process.exit(exitCode)
  }
}

main()
