import { defineConfig } from 'tsup'

export default defineConfig({
  entry: {
    db: 'src/db/index.ts',
  },
  format: ['cjs', 'esm'],
  dts: true,
  splitting: false,
  sourcemap: true,
  clean: true,
  treeshake: true,
  minify: false,
  platform: 'node',
})
