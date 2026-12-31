// Brings the gem migrations already installed in server/ up to date with their
// gem files. Each keeps its version number and its "comes from" line. Migrations
// the starter owns, or whose gem file is gone, stay as they are.
import fs from 'node:fs'
import path from 'node:path'

const installed = 'server/db/migrate'
// Rails puts the "comes from" line below these.
const magicComments =
  /^(?:#(?:.*\b(?:en)?coding:\s*\S+|\s*frozen_string_literal:\s*(?:true|false)).*\n)*/

// Rails drops the underscores before numbers from the names of installed files.
const key = (version: string, title: string) => `${version} ${title.replaceAll('_', '')}`

const sources = new Map(
  fs
    .globSync('spree/**/db/migrate/*.rb', { exclude: ['**/spec/**', '**/node_modules/**'] })
    .map((file) => {
      const [version, ...title] = path.basename(file, '.rb').split('_')
      return [key(version, title.join('_')), file]
    }),
)

for (const name of fs.existsSync(installed) ? fs.readdirSync(installed) : []) {
  const file = path.join(installed, name)
  const [, title] = name.match(/^\d+_(\w+)\.\w+\.rb$/) ?? []
  if (!title) continue
  const copy = fs.readFileSync(file, 'utf8')
  const [origin, version] =
    copy.match(/^# This migration comes from \S+ \(originally (\d+)\)\n/m) ?? []
  const source = origin && sources.get(key(version, title))
  if (!source) continue

  const [magic] = fs.readFileSync(source, 'utf8').match(magicComments) ?? ['']
  const body = fs.readFileSync(source, 'utf8').slice(magic.length)
  const gap = magic && body.startsWith('\n') ? '\n' : ''
  const refreshed = `${magic}${gap}${origin}${body.slice(gap.length)}`
  if (refreshed === copy) continue
  fs.writeFileSync(file, refreshed)
  console.log(`▸ Updated ${file}`)
}
