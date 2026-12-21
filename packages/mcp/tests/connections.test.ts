import { once } from 'node:events'
import { createServer } from 'node:http'
import type { AddressInfo } from 'node:net'
import { createClient } from '@spree/sdk'
import { afterEach, describe, expect, it } from 'vitest'
import { createStoreMcpHandler } from '../src/store'
import { STORE_RECORD } from './support'

const servers: ReturnType<typeof createServer>[] = []

afterEach(async () => {
  for (const server of servers.splice(0)) {
    server.closeAllConnections()
    server.close()
  }
})

describe('connections to the Store API', () => {
  it('keeps its connections open across the calls tools make', async () => {
    let connections = 0
    let calls = 0
    const server = createServer((request, response) => {
      calls += 1
      const path = new URL(request.url ?? '/', 'http://api.test').pathname
      const answers: Record<string, [number, unknown]> = {
        '/api/v3/store/store': [200, STORE_RECORD],
        '/api/v3/store/markets/resolve': [
          404,
          { error: { code: 'record_not_found', message: 'No market' } },
        ],
        '/api/v3/store/markets': [
          200,
          { data: [{ id: 'mkt_1', currency: 'USD', default: true }], meta: {} },
        ],
        '/api/v3/store/products': [200, { data: [], meta: {} }],
      }
      const [status, body] = answers[path] ?? [
        404,
        { error: { code: 'record_not_found', message: path } },
      ]
      response.writeHead(status, { 'content-type': 'application/json' })
      response.end(JSON.stringify(body))
    })
    server.on('connection', () => {
      connections += 1
    })
    servers.push(server)
    server.listen(0, '127.0.0.1')
    await once(server, 'listening')
    const { port } = server.address() as AddressInfo

    const client = createClient({
      baseUrl: `http://127.0.0.1:${port}`,
      publishableKey: 'pk_server',
      retry: false,
    })
    const handler = createStoreMcpHandler({ client, getCallerAddress: () => '203.0.113.7' })
    const search = () =>
      handler(
        new Request('https://shop.example.test/mcp', {
          method: 'POST',
          headers: {
            'content-type': 'application/json',
            accept: 'application/json, text/event-stream',
          },
          body: JSON.stringify({
            jsonrpc: '2.0',
            id: 1,
            method: 'tools/call',
            params: {
              name: 'search_catalog',
              arguments: {
                catalog: { filters: { price: { min: 1000 } }, context: { address_country: 'XX' } },
              },
            },
          }),
        }),
      )
    const response = await search()
    await search()

    expect(response.status).toBe(200)
    // The key check, then two market reads and the search each time: seven
    // calls. Node's fetch opens a second connection while the first is still
    // being released, then reuses both.
    expect(calls).toBe(7)
    expect(connections).toBeLessThanOrEqual(2)
  })
})
