import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { type TestContext, test } from 'node:test'
import { testRepo } from '../lib/test-repo.mts'

const v3 = 'spree/api/v3'
const specs = [
  'spree/core/spec/models/spree/product_spec.rb',
  'spree/core/spec/lib/spree/money_spec.rb',
  'spree/core/spec/i18n_spec.rb',
  `spree/api/spec/controllers/${v3}/admin/orders_controller_spec.rb`,
  `spree/api/spec/integration/${v3}/admin/orders_spec.rb`,
  `spree/api/spec/integration/${v3}/admin/orders/items_spec.rb`,
  `spree/api/spec/integration/${v3}/admin/products_spec.rb`,
  `spree/api/spec/integration/${v3}/store/products_spec.rb`,
  'spree/providers/stripe/spec/models/spree_stripe/gateway_spec.rb',
]

function setup(t: TestContext) {
  const repo = testRepo(t, Object.fromEntries(specs.map((spec) => [spec, ''])))
  const run = (...args: string[]) => {
    const { SPREE_TEST_BASE: _, ...env } = process.env
    const script = path.join(import.meta.dirname, 'changed.mts')
    return spawnSync(process.execPath, [script, ...args], { cwd: repo.root, encoding: 'utf8', env })
  }
  const listed = (...files: string[]) => {
    for (const file of files) repo.write(file, 'changed')
    return run('--list')
      .stdout.split('\n')
      .filter((line) => line.startsWith('    '))
      .map((line) => line.trim())
  }
  return { repo, run, listed }
}

test('maps models, lib files, locales and provider gems to their specs', (t) => {
  const { listed } = setup(t)
  const files = [
    'spree/core/app/models/spree/product.rb',
    'spree/core/lib/spree/money.rb',
    'spree/core/config/locales/en.yml',
    'spree/providers/stripe/app/models/spree_stripe/gateway.rb',
  ]
  assert.deepEqual(listed(...files), [
    'spec/i18n_spec.rb',
    'spec/lib/spree/money_spec.rb',
    'spec/models/spree/product_spec.rb',
    'spec/models/spree_stripe/gateway_spec.rb',
  ])
})

test('maps an API controller to its own spec and every integration spec under its name', (t) => {
  const { listed } = setup(t)
  assert.deepEqual(listed(`spree/api/app/controllers/${v3}/admin/orders_controller.rb`), [
    `spec/controllers/${v3}/admin/orders_controller_spec.rb`,
    `spec/integration/${v3}/admin/orders/items_spec.rb`,
    `spec/integration/${v3}/admin/orders_spec.rb`,
  ])
})

test('maps a serializer to the integration specs of its own API', (t) => {
  const { listed } = setup(t)
  assert.deepEqual(listed(`spree/api/app/serializers/${v3}/product_serializer.rb`), [
    `spec/integration/${v3}/store/products_spec.rb`,
  ])
})

test('lists files without a spec, except Markdown and spec support', (t) => {
  const { listed } = setup(t)
  const migration = 'spree/core/db/migrate/1_add.rb'
  assert.deepEqual(listed(migration, 'spree/core/README.md', 'spree/core/spec/support/x.rb'), [
    migration,
  ])
})

test('records the tested files for the push gate only when the specs pass', (t) => {
  const { repo, run } = setup(t)
  const record = path.join(repo.root, '.git/spree-tested')
  repo.write('spree/core/app/models/spree/product.rb', 'changed')

  repo.write('scripts/test/rspec', '#!/bin/sh\nexit 1\n', 0o755)
  assert.equal(run().status, 1)
  assert.equal(fs.existsSync(record), false)

  repo.write('scripts/test/rspec', '#!/bin/sh\nexit 0\n', 0o755)
  assert.equal(run().status, 0)
  assert.equal(repo.git('status', '--porcelain').includes('A '), false)
  repo.commit()
  assert.equal(fs.readFileSync(record, 'utf8'), repo.git('rev-parse', 'HEAD^{tree}'))
})
