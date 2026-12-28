import { describe, expect, it } from 'vitest'
import { checkSignatures, readSignatures } from '../src/store/signature'

// Signed by `Spree::HttpSignatures`, which signs order webhooks in Rails.
const JWK = {
  kty: 'EC',
  crv: 'P-256',
  x: 'DslW9S7tk3fVlpDW3MSXhXILj05eDo2W1sCxN7zgfuk',
  y: 'fbzThSG7TGNGBDAfmDwFlolXanKg-cIidWywP6M1P2g',
  kid: 'O8uQmX5YNTBSPaOn3jM9EB8t2gSvsXx8Z1cmh1CYDh4',
}
const BODY =
  '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"create_cart","arguments":{"cart":{"line_items":[]}}}}'
const HEADERS = {
  'Content-Type': 'application/json',
  'UCP-Agent': 'profile="https://agent.example/ucp"',
  'Idempotency-Key': 'a-key',
  'Content-Digest': 'sha-256=:1rXCJJTHJo/Np6TnqDVfzyhCPMCQEWfC5BPSjz/lRG0=:',
  'Signature-Input':
    'sig1=("@method" "@authority" "@path" "ucp-agent" "idempotency-key" "content-digest" "content-type");created=1766000000;keyid="O8uQmX5YNTBSPaOn3jM9EB8t2gSvsXx8Z1cmh1CYDh4"',
  Signature:
    'sig1=:/tYZ2BQNUTx+EbQRyMCPMq8sEODM2Eu7Fl1qvAxz/qSOrXOl84HC6UzP5XEOXISo8Z6vsi2oUJAAAWCRc/jWhw==:',
}

function check(address: string) {
  const candidates = readSignatures({
    method: 'POST',
    address: new URL(address),
    headers: new Headers(HEADERS),
    body: new TextEncoder().encode(BODY),
  })
  return Array.isArray(candidates) ? checkSignatures(candidates, [JWK]) : candidates
}

describe('a request signed by Rails', () => {
  it('verifies at the address it was signed for, and at no other', () => {
    expect(check('https://shop.example.test/mcp')).toBeNull()
    expect(check('https://SHOP.example.test:443/mcp')).toBeNull()
    expect(check('https://shop.example.test:8443/mcp')?.code).toBe('signature_invalid')
    expect(check('https://shop.example.test/us/mcp')?.code).toBe('signature_invalid')
  })
})
