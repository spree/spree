import assert from 'node:assert/strict'
import { test } from 'node:test'
import { parse } from 'yaml'
import { sortText } from './sort-paths.mts'

const source = `openapi: 3.0.3
paths:
  "/api/v3/store/wishlists":
    get:
      tags:
      - Wishlists
  "/api/v3/store/companies":
    get:
      tags:
      - Companies
  "/api/v3/store/auth/login":
    post:
      tags:
      - Authentication
  "/api/v3/store/carts":
    get:
      tags:
      - Carts
    post:
      tags:
      - Carts
      - "Reports: Daily"
tags:
- name: Wishlists
  description: Customer wishlists
- name: Authentication
  description: Customer authentication (login, logout, token
    refresh)
- name: Carts
components: {}
`
const sorted = parse(sortText(source))

test('orders paths alphabetically by tag, Authentication first', () => {
  assert.deepEqual(Object.keys(sorted.paths), [
    '/api/v3/store/auth/login',
    '/api/v3/store/carts',
    '/api/v3/store/companies',
    '/api/v3/store/wishlists',
  ])
})

test('rewrites the tags block in the same order, adding every undeclared operation tag', () => {
  assert.deepEqual(sorted.tags, [
    {
      name: 'Authentication',
      description: 'Customer authentication (login, logout, token refresh)',
    },
    { name: 'Carts' },
    { name: 'Companies' },
    { name: 'Reports: Daily' },
    { name: 'Wishlists', description: 'Customer wishlists' },
  ])
})

test('keeps everything else intact', () => {
  assert.deepEqual(Object.keys(sorted.paths['/api/v3/store/carts']), ['get', 'post'])
  assert.deepEqual(sorted.components, {})
})

test('changes nothing in a sorted file', () => {
  const once = sortText(source)
  assert.equal(sortText(once), once)
})
