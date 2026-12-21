/**
 * Points the integration tests at this worktree's Rails server (`pnpm wt:dev`)
 * and makes the keys they use: a server-side publishable key for the
 * handler, and one marked as a browser key, which it must refuse. It also
 * dates the sample products when none is dated, for the newest-products
 * question.
 */
import { execFileSync } from 'node:child_process'
import { resolve } from 'node:path'
import type { TestProject } from 'vitest/node'

const ROOT = resolve(__dirname, '../../../..')

const KEYS_RUBY = `
  require "json"
  store = Spree::Store.default
  keys = store.api_keys.publishable
  server_side = keys.find_by(name: "@spree/mcp integration", server_side: true, revoked_at: nil) ||
    store.api_keys.create!(name: "@spree/mcp integration", key_type: "publishable", server_side: true, skip_admin_notification: true)
  browser = keys.find_by(name: "@spree/mcp integration (browser)", server_side: false, revoked_at: nil) ||
    store.api_keys.create!(name: "@spree/mcp integration (browser)", key_type: "publishable", server_side: false, skip_admin_notification: true)
  # The sample data dates no product, so "newest" would order nothing. Give
  # each one a past date, once, newest last created; dated data is left alone.
  products = store.products
  unless products.where.not(available_on: nil).exists?
    products.order(:created_at, :id).each_with_index do |product, index|
      product.update_columns(available_on: Time.current.beginning_of_day - (products.count - index).days, updated_at: Time.current)
    end
  end
  puts JSON.generate(server_side_key: server_side.token, browser_key: browser.token)
`

export default async function setup(project: TestProject) {
  const baseUrl =
    process.env.SPREE_API_URL ??
    execFileSync('bash', ['-c', 'source scripts/worktree/lib.sh && rails_url'], {
      cwd: ROOT,
      encoding: 'utf-8',
    }).trim()

  const up = await fetch(`${baseUrl}/up`).catch((error: Error) => error)
  if (up instanceof Error || !up.ok) {
    throw new Error(`No Rails server answers at ${baseUrl}. Start one with \`pnpm wt:dev\`.`)
  }

  const output = execFileSync('bin/rails', ['runner', KEYS_RUBY], {
    cwd: resolve(ROOT, 'server'),
    encoding: 'utf-8',
  })
  const keys = JSON.parse(output.trim().split('\n').pop()!)

  project.provide('baseUrl', baseUrl)
  project.provide('serverSideKey', keys.server_side_key)
  project.provide('browserKey', keys.browser_key)
}

declare module 'vitest' {
  export interface ProvidedContext {
    baseUrl: string
    serverSideKey: string
    browserKey: string
  }
}
