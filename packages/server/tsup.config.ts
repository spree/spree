import { defineConfig, type Options } from 'tsup'

const shared: Options = {
  entry: {
    db: 'src/db/index.ts',
  },
  splitting: false,
  treeshake: true,
  minify: false,
  platform: 'node',
}

// CommonJS code gets types of its own but loads the same file. With a second build,
// an app and an extension in different formats would each have their own tables, and
// `createReadOnlyDb` would refuse the extension's relations.
export default defineConfig([
  { ...shared, format: ['esm'], dts: true, sourcemap: true, clean: true },
  { ...shared, format: ['cjs'], dts: { only: true } },
])
