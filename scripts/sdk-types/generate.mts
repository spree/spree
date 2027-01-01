// Writes the SDK types that come from the JSON in packages/sdk-core/schemas:
// value lists, webhook events and preferences. The Rails app exports that JSON;
// `rake typelizer:generate` does both. The settings of the models in @spree/server
// come from packages/server/schemas.
//
//   pnpm generate:sdk-types
import fs from 'node:fs'
import path from 'node:path'
import { type EnumList, renderEnums } from './enums.mts'
import { INDEX_EXPORT, type PreferenceFamily, renderPreferences } from './preferences.mts'
import { type RailsTables, renderServerPreferences } from './server-preferences.mts'
import {
  renderWebhookEventSchemas,
  renderWebhookEventTypes,
  type WebhookEvent,
} from './webhook-events.mts'

const packages = path.resolve(import.meta.dirname, '../../packages')

const read = <T,>(name: string): T =>
  JSON.parse(fs.readFileSync(path.join(packages, 'sdk-core/schemas', `${name}.json`), 'utf8'))

const write = (file: string, content: string) =>
  fs.writeFileSync(path.join(packages, file), content)

write('core/src/enums.generated.ts', renderEnums(read<EnumList[]>('enums')))

const events = read<WebhookEvent[]>('webhook-events')
write('sdk/src/webhooks/generated/events.ts', renderWebhookEventTypes(events))
write('sdk/src/webhooks/generated/schemas.ts', renderWebhookEventSchemas(events))

const families = read<PreferenceFamily[]>('preferences')
for (const [sdk, sdkFamilies] of [
  ['admin-sdk', families],
  ['seller-sdk', families.filter(({ seller }) => seller)],
] as const) {
  write(`${sdk}/src/types/preferences.ts`, renderPreferences(sdkFamilies))

  const index = `${sdk}/src/types/generated/index.ts`
  const current = fs.readFileSync(path.join(packages, index), 'utf8')
  if (!current.includes(INDEX_EXPORT)) write(index, current + INDEX_EXPORT)
}

const tables: RailsTables = JSON.parse(
  fs.readFileSync(path.join(packages, 'server/schemas/rails.json'), 'utf8'),
)
for (const [file, content] of Object.entries(renderServerPreferences(tables))) {
  write(`server/${file}`, content)
}

console.log('Generated value lists, webhook events and preference types from packages/*/schemas')
