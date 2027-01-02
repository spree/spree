import * as p from '@clack/prompts'
import type { Command } from 'commander'
import { backendTaskCommand, SEED_TASK } from '../backend.js'
import { detectProject } from '../context.js'
import { captureBackend } from '../runner.js'

export function registerSeedCommand(program: Command): void {
  program
    .command('seed')
    .description('Seed the database')
    .action(async () => {
      const ctx = detectProject()

      const s = p.spinner()
      s.start('Seeding database...')
      await captureBackend(ctx, backendTaskCommand(SEED_TASK))
      s.stop('Database seeded.')
    })
}
