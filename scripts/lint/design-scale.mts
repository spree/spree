// Keeps the dashboards on the design system's steps. Fails on a class that
// names a value between them: half-step or made-up spacing, a text size or
// weight outside the type scale, a corner in pixels.
//
// Controls (`dashboard-ui/src/ui` and the field trigger) are exempt from the
// spacing rule: a control fixes its own height, so its padding is set to
// centre the text inside it.
import { readFileSync } from 'node:fs'
import { glob } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

export interface Finding {
  line: number
  className: string
  hint: string
}

const START = String.raw`(?<![\w-])`

const SPACING = {
  pattern: new RegExp(
    String.raw`${START}-?(?:[pm][xytblrse]?|gap(?:-[xy])?|space-[xy])-(?:[123]\.5(?![\w.])|\[-?[\d.]+(?:px|rem)\])`,
    'g',
  ),
  hint: 'use a step of 4px: 1, 2, 3, 4, 6, 8 or 12',
}

const RULES = [
  {
    pattern: new RegExp(String.raw`${START}text-\[[\d.]+(?:px|rem)\]`, 'g'),
    hint: 'use text-xs, text-base, text-lg, text-xl or text-2xl',
  },
  {
    pattern: new RegExp(String.raw`${START}font-(?:bold|extrabold|black|\[\d+\])(?![\w-])`, 'g'),
    hint: 'use font-normal, font-medium or font-semibold',
  },
  {
    pattern: new RegExp(String.raw`${START}rounded(?:-[a-z]{1,2})?-\[(?:[3-9]|\d{2,})px\]`, 'g'),
    hint: 'use rounded-sm, rounded-md, rounded-xl, rounded-card or rounded-2xl',
  },
]

export function findOffScale(source: string, { spacing = true } = {}): Finding[] {
  const rules = spacing ? [SPACING, ...RULES] : RULES
  return source
    .split('\n')
    .flatMap((text, index) =>
      rules.flatMap(({ pattern, hint }) =>
        [...text.matchAll(pattern)].map(([className]) => ({ line: index + 1, className, hint })),
      ),
    )
}

const CONTROLS = ['packages/dashboard-ui/src/ui/', 'packages/dashboard-ui/src/lib/field-trigger.ts']
/** Set by eye against the sheet's edge; the comment beside it says why. */
const ALLOWED = ['me-[5px]']
const PACKAGES =
  'packages/{dashboard,dashboard-core,dashboard-ui,seller-dashboard}/src/**/*.{ts,tsx}'

async function main() {
  const root = resolve(import.meta.dirname, '../..')
  let count = 0
  for await (const file of glob(PACKAGES, { cwd: root })) {
    const spacing = !CONTROLS.some((path) => file.startsWith(path))
    for (const { line, className, hint } of findOffScale(
      readFileSync(resolve(root, file), 'utf8'),
      { spacing },
    )) {
      if (ALLOWED.includes(className)) continue
      count++
      console.error(`${file}:${line} ${className}: ${hint}`)
    }
  }
  if (count > 0) {
    console.error(`\n${count} classes are off the design scale.`)
    process.exitCode = 1
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) await main()
