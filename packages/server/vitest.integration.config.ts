import { defineConfig } from 'vitest/config'

// Runs against a database Rails migrated and filled: scripts/test/typescript-models.
export default defineConfig({
  test: {
    environment: 'node',
    include: ['tests/integration/**/*.test.ts'],
    testTimeout: 30_000,
  },
})
