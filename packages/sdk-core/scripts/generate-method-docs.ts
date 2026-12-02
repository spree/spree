import { writeFileSync } from 'node:fs'
import path from 'node:path'
import { renderMethodDocs } from './method-docs'

// Runs from the SDK package (its `docs:examples` script) and rewrites the
// `@example` and `@see` tags on its client's methods from `examples/` and the
// API reference. With `--check` it writes nothing and fails when the file is
// out of date.
//
//   tsx ../sdk-core/scripts/generate-method-docs.ts admin [--check]

const api = process.argv[2]
if (api !== 'store' && api !== 'admin' && api !== 'seller') {
  throw new Error('Usage: generate-method-docs.ts <store|admin|seller> [--check]')
}

const result = renderMethodDocs(api, process.cwd())
const summary =
  `${result.methods} methods: ${result.withExample.length} with an example, ` +
  `${result.withLink} with an API reference link`

for (const example of result.unmatchedExamples) {
  console.warn(`No client method for the example ${example}`)
}

if (process.argv.includes('--check')) {
  if (result.generated !== result.current) {
    console.error(
      `${result.file} is out of date. Run \`pnpm docs:examples\` and commit the result.`,
    )
    process.exit(1)
  }
  console.log(`${result.file} is up to date (${summary}).`)
} else {
  writeFileSync(path.join(process.cwd(), result.file), result.generated)
  console.log(`Wrote ${result.file} (${summary}).`)
}
