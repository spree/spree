import { describe, expect, it } from 'vitest'
import { createDecrypt, parseEnvelope } from '../src/db/encryption'

// Encrypted by Rails; the integration tests compare with what it writes today.
const ENCRYPTED = {
  random: '{"p":"plhTwQ==","h":{"iv":"5gTX2Lr7OzfHy4/+","at":"z7gurVzg7SnvTCpZzihG+A=="}}',
  deterministic: '{"p":"ZHiFUA==","h":{"iv":"XBJwQRWCbtEXMlQC","at":"OgF+x2D+OWXqOw0pLyd66g=="}}',
  compressed:
    '{"p":"nzucpcip1k0K4ZhLve/1s3PM7+ekMuT2D02klbDO5UJ1d/8q","h":{"iv":"eDb2unmc6+zMLix9","at":"jWOIaerwwF5SJvU1nEEohQ==","c":true}}',
  sha1: '{"p":"tuYltw==","h":{"iv":"zwc5XE8mR602M2OX","at":"G37xolcxSy5Ak+sLVOUh8A=="}}',
  otherKey: '{"p":"3ZEsFg==","h":{"iv":"mknfHgXKJaOta0Al","at":"gBAnHiK4phjv3gP+A78l9Q=="}}',
}
const KEYS = {
  ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY: 'primary',
  ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY: 'deterministic',
  ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT: 'salt',
}

function read(value: string, env: NodeJS.ProcessEnv = KEYS) {
  const envelope = parseEnvelope(value)
  if (!envelope) throw new Error('not an envelope')
  return createDecrypt(env)(envelope)
}

describe('createDecrypt', () => {
  it('opens what Rails encrypts, in every supported mode', () => {
    expect(read(ENCRYPTED.random)).toBe('Zoë')
    expect(read(ENCRYPTED.deterministic)).toBe('Zoë')
    expect(read(ENCRYPTED.compressed)).toBe('Long enough to compress. '.repeat(10))
    expect(read(ENCRYPTED.sha1, { ...KEYS, SPREE_ENCRYPTION_HASH_DIGEST: 'SHA1' })).toBe('Zoë')
  })

  it('returns null for a value the keys do not open, or without keys', () => {
    expect(read(ENCRYPTED.otherKey)).toBeNull()
    expect(read(ENCRYPTED.sha1)).toBeNull()
    expect(read(ENCRYPTED.random, {})).toBeNull()
  })

  it('returns null for a value that was changed or whose tag was cut short', () => {
    expect(read(ENCRYPTED.random.replace('plhT', 'plhU'))).toBeNull()
    expect(read(ENCRYPTED.random.replace('z7gurVzg7SnvTCpZzihG+A==', 'z7gurQ=='))).toBeNull()
  })
})

describe('parseEnvelope', () => {
  it.each([
    'plain',
    '',
    '{"p":',
    '{"p":"a"}',
    '{"p":1,"h":{"iv":"a","at":"b"}}',
    '{"p":"a","h":null}',
  ])('leaves %j alone', (value) => {
    expect(parseEnvelope(value)).toBeUndefined()
  })
})
