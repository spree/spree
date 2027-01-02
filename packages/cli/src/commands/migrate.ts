import * as p from '@clack/prompts'
import { type Command, InvalidArgumentError } from 'commander'
import pc from 'picocolors'
import { APPLY_MIGRATIONS, MIGRATE, MIGRATE_STATUS, rollbackCommand } from '../backend.js'
import { detectProject } from '../context.js'
import { warnDeprecated } from '../deprecation.js'
import { runBackend } from '../runner.js'

export function registerMigrateCommand(program: Command): void {
  program
    .command('migrate')
    .description('Install pending Spree migrations, then run them (inside an image: run them only)')
    .argument('[args...]')
    .allowUnknownOption(true)
    .passThroughOptions(true)
    .action(async (args: string[]) => {
      if (args.length > 0) {
        warnDeprecated(
          `spree migrate ${args.join(' ')}`,
          `spree migrate, or spree exec bin/rails db:migrate ${args.join(' ')}`,
        )
      }
      const ctx = detectProject()

      // The migration tasks are silent when there's nothing to do, which
      // leaves the operator wondering whether anything ran.
      if (ctx.mode === 'direct') {
        console.log(`\n${pc.bold('→ Running pending migrations...')}`)
        await runBackend(ctx, [...APPLY_MIGRATIONS, ...args])
      } else {
        console.log(`\n${pc.bold('→ Installing + running pending Spree migrations...')}`)
        await runBackend(ctx, [...MIGRATE, ...args], {
          edgeHint: 'the edge boot installs and runs pending migrations itself',
        })
      }

      p.note(
        `Run ${pc.bold('spree migrate:status')} to inspect the migration log.`,
        'Migrations up to date',
      )
    })

  program
    .command('migrate:rollback')
    .description('Roll back the last migration (`--steps n` to roll back n)')
    .option('--steps <n>', 'number of migrations to roll back', parseSteps)
    .argument('[args...]')
    // No passThroughOptions: --steps must be read wherever it appears, even
    // after a raw `STEP=2` left over from the deprecated form.
    .allowUnknownOption(true)
    .action(async (rawArgs: string[], flags: { steps?: number }) => {
      // An explicit --steps wins over a raw STEP=, so the two never both reach the backend.
      const args = flags.steps ? rawArgs.filter((arg) => !arg.startsWith('STEP=')) : rawArgs
      if (args.length > 0) {
        const step = args.length === 1 && args[0].startsWith('STEP=') ? args[0] : undefined
        warnDeprecated(
          `spree migrate:rollback ${args.join(' ')}`,
          step
            ? `spree migrate:rollback --steps ${step.slice('STEP='.length)}`
            : `spree exec bin/rails db:rollback ${args.join(' ')}`,
        )
      }
      const ctx = detectProject()
      await runBackend(ctx, rollbackCommand(flags.steps, args))
    })

  program
    .command('migrate:status')
    .description('Show which migrations have run')
    .action(async () => {
      const ctx = detectProject()
      await runBackend(ctx, MIGRATE_STATUS)
    })
}

function parseSteps(value: string): number {
  const steps = Number(value)
  if (!Number.isInteger(steps) || steps < 1) {
    throw new InvalidArgumentError(`must be a positive whole number, got "${value}"`)
  }
  return steps
}
