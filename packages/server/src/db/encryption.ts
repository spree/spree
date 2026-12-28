import { createDecipheriv, pbkdf2Sync } from 'node:crypto'
import { inflateSync } from 'node:zlib'

/** What Rails stores for an encrypted attribute; every value is base64. */
interface Envelope {
  p: string
  h: { iv: string; at: string; c?: boolean }
}

export type Decrypt = (envelope: Envelope) => string | null

// ActiveSupport::KeyGenerator's defaults, which Active Record Encryption uses.
const ITERATIONS = 2 ** 16
const KEY_LENGTH = 32
const AUTH_TAG_LENGTH = 16

/** The envelope in a column's value, or `undefined` for a plain one. */
export function parseEnvelope(value: string): Envelope | undefined {
  if (!value.startsWith('{"p":')) return undefined

  try {
    const { p, h } = JSON.parse(value)
    if ([p, h?.iv, h?.at].every((part) => typeof part === 'string')) return { p, h }
  } catch {
    // Not JSON, so not an envelope.
  }
  return undefined
}

/**
 * Decrypts Rails' Active Record Encryption values with the keys Rails reads from
 * the environment. The result is `null` for a value none of them opens.
 */
export function createDecrypt(env: NodeJS.ProcessEnv = process.env): Decrypt {
  const salt = env.ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT
  const digest = env.SPREE_ENCRYPTION_HASH_DIGEST || 'SHA256'
  const passwords = [
    env.ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY,
    env.ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY,
  ]
  const keys = salt
    ? passwords.flatMap((password) =>
        password ? [pbkdf2Sync(password, salt, ITERATIONS, KEY_LENGTH, digest)] : [],
      )
    : []

  return ({ p, h }) => {
    const tag = Buffer.from(h.at, 'base64')
    // A shorter tag is easier to forge, and Node accepts one.
    if (tag.length !== AUTH_TAG_LENGTH) return null

    for (const key of keys) {
      try {
        const decipher = createDecipheriv('aes-256-gcm', key, Buffer.from(h.iv, 'base64'))
        decipher.setAuthTag(tag)
        const data = Buffer.concat([decipher.update(Buffer.from(p, 'base64')), decipher.final()])
        return (h.c ? inflateSync(data) : data).toString('utf8')
      } catch {
        // Encrypted with another key.
      }
    }
    return null
  }
}
