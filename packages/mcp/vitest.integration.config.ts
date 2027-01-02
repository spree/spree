import { defineConfig } from 'vitest/config'

// Runs against this worktree's Rails server: start it with `pnpm wt:dev`.
export default defineConfig({
  test: {
    environment: 'node',
    include: ['tests/integration/**/*.test.ts'],
    globalSetup: ['./tests/integration/global-setup.ts'],
    testTimeout: 30_000,
  },
})
