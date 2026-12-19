import * as p from '@clack/prompts'
import type { Command } from 'commander'
import { printTable } from 'console-table-printer'
import pc from 'picocolors'
import { spreeTask } from '../backend.js'
import { mintApiKey, tokenPrefix } from '../config.js'
import { detectProject } from '../context.js'
import { captureTask } from '../docker.js'

export function registerApiKeyCommand(program: Command): void {
  const apiKey = program.command('api-key').description('Manage API keys')

  apiKey
    .command('create')
    .description('Create an API key')
    .option('--name <name>', 'key name')
    .option('--type <type>', 'key type: publishable or secret')
    .option(
      '--scopes <scopes>',
      'comma-separated scopes for secret keys (e.g. read_all or read_orders,write_products)',
    )
    .action(async (flags: { name?: string; type?: string; scopes?: string }) => {
      const ctx = detectProject()

      let name = flags.name
      let keyType = flags.type
      let scopes = flags.scopes

      if (!name) {
        const result = await p.text({
          message: 'Key name:',
          placeholder: 'My Storefront',
          validate(value) {
            if (!value) return 'Name is required'
            return undefined
          },
        })
        if (p.isCancel(result)) {
          p.cancel('Cancelled.')
          process.exit(0)
        }
        name = result
      }

      if (!keyType) {
        const result = await p.select({
          message: 'Key type:',
          options: [
            { value: 'publishable', label: 'Publishable (for storefronts)' },
            { value: 'secret', label: 'Secret (for server-to-server)' },
          ],
        })
        if (p.isCancel(result)) {
          p.cancel('Cancelled.')
          process.exit(0)
        }
        keyType = result as string
      }

      if (keyType !== 'publishable' && keyType !== 'secret') {
        throw new Error('Key type must be "publishable" or "secret".')
      }

      // Secret keys require at least one scope (server-side validation).
      if (keyType === 'secret' && !scopes) {
        const result = await p.text({
          message: 'Scopes (comma-separated):',
          placeholder: 'read_all',
          initialValue: 'read_all',
          validate(value) {
            if (!value) return 'Secret keys require at least one scope'
            return undefined
          },
        })
        if (p.isCancel(result)) {
          p.cancel('Cancelled.')
          process.exit(0)
        }
        scopes = result
      }

      const s = p.spinner()
      s.start('Creating API key...')

      const token = await mintApiKey(ctx.projectDir, {
        name,
        keyType,
        scopes:
          keyType === 'secret' && scopes ? scopes.split(',').map((scope) => scope.trim()) : [],
      })

      s.stop('API key created.')

      const lines = [
        `${pc.bold('Name:')}  ${name}`,
        `${pc.bold('Type:')}  ${keyType}`,
        `${pc.bold('Token:')} ${pc.cyan(token)}`,
      ]

      if (keyType === 'secret') {
        lines.push(`${pc.bold('Scopes:')} ${scopes}`)
        lines.push('')
        lines.push(pc.yellow('Save this token now — secret keys cannot be retrieved later.'))
      }

      p.note(lines.join('\n'), 'API Key')
    })

  apiKey
    .command('list')
    .description('List API keys')
    .option('--json', 'print the keys as JSON')
    .action(async (flags: { json?: boolean }) => {
      const ctx = detectProject()

      // The spinner writes to stdout, which --json keeps for the JSON alone.
      const s = flags.json ? null : p.spinner()
      s?.start('Fetching API keys...')

      const stdout = await captureTask(spreeTask('cli:list_api_keys'), ctx.projectDir)
      s?.stop('')

      const keys = stdout
        .trim()
        .split('\n')
        .filter(Boolean)
        .map((line) => {
          // Only the name can hold a `|`: it sits between the first field and the last four.
          const fields = line.split('|')
          const [id = ''] = fields
          const [type = '', token = '', created = '', status = ''] = fields.slice(-4)
          const name = fields.slice(1, -4).join('|')
          // The server keeps only a secret key's digest and prints its prefix;
          // cutting it here too means a full secret key is never printed.
          const secret = type === 'secret'
          return {
            id,
            name,
            type,
            token: secret ? null : token,
            token_prefix: tokenPrefix(token),
            created_at: created,
            status,
          }
        })

      if (flags.json) {
        console.log(JSON.stringify(keys, null, 2))
        return
      }

      if (keys.length === 0) {
        p.log.info('No API keys found.')
        return
      }

      printTable(
        keys.map((key) => ({
          ID: key.id,
          Name: key.name,
          Type: key.type,
          Token: key.token ?? `${key.token_prefix}…`,
          Created: key.created_at,
          Status: key.status === 'active' ? pc.green(key.status) : pc.red(key.status),
        })),
      )
    })

  apiKey
    .command('revoke')
    .description('Revoke an API key')
    .argument('<id>', 'ID of the key to revoke (from api-key list)')
    .action(async (id: string) => {
      const ctx = detectProject()

      const s = p.spinner()
      s.start('Revoking API key...')

      const stdout = await captureTask(spreeTask('cli:revoke_api_key'), ctx.projectDir, {
        ID: id,
      })
      const name = stdout.trim()

      s.stop(`API key "${name}" revoked.`)
    })
}
