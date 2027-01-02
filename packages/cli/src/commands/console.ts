import type { Command } from 'commander'
import { CONSOLE } from '../backend.js'
import { detectProject } from '../context.js'
import { runBackend } from '../runner.js'

export function registerConsoleCommand(program: Command): void {
  program
    .command('console')
    .description('Open an interactive backend console')
    .action(async () => {
      const ctx = detectProject()
      // When web is down — a crash-looping container is exactly when an
      // inspection console is most useful — fall back to a one-off `compose run`
      // console against the same warm DB (its depends_on health-waits postgres).
      await runBackend(ctx, CONSOLE, {
        edgeHint: 'then open the console',
      })
    })
}
