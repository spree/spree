import { describe, expect, it } from 'vitest'
import { z } from 'zod'
import { createStoreMcpHandler, defineStoreTool } from '../src/store'
import { storefrontLink } from '../src/store/storefront-link'
import { AGENT_IP, callTool, STORE_RECORD, stubApi } from './support'

const cart = { id: 'cart_abc123', token: 'tok en/1' }
const resume = ({ id, token }: { id: string; token: string }) =>
  `/us/en/cart/resume?${new URLSearchParams({ id, token })}`

const checkoutLink = (url: string | null, path: typeof resume | undefined, of: typeof cart) =>
  storefrontLink(url, 'checkoutPath', path, of)

describe('storefrontLink', () => {
  it("puts the store's storefront URL in front of the host's path", () => {
    expect(checkoutLink('https://shop.example.test', resume, cart)).toBe(
      'https://shop.example.test/us/en/cart/resume?id=cart_abc123&token=tok+en%2F1',
    )
  })

  it('gives no link without a storefront URL setting or a checkout path', () => {
    expect(checkoutLink(null, resume, cart)).toBeNull()
    expect(checkoutLink('', resume, cart)).toBeNull()
    expect(checkoutLink('https://shop.example.test', undefined, cart)).toBeNull()
  })

  it('never sends the token to a plain http address, except a loopback one', () => {
    expect(checkoutLink('http://shop.example.test', resume, cart)).toBeNull()
    expect(checkoutLink('http://localhost:3001', resume, cart)).toMatch(
      /^http:\/\/localhost:3001\/us\/en\/cart\/resume\?/,
    )
    expect(checkoutLink('http://[::1]:3001', resume, cart)).toMatch(/^http:\/\/\[::1\]:3001\//)
  })

  it('refuses a path that is not one, and never leaves the storefront', () => {
    expect(() =>
      checkoutLink('https://shop.example.test', () => 'https://evil.test/x', cart),
    ).toThrow(/single "\/"/)
    expect(() => checkoutLink('https://shop.example.test', () => '//evil.test/x', cart)).toThrow(
      /single "\/"/,
    )
    expect(checkoutLink('https://shop.example.test', () => '/\\evil.test/x', cart)).toBeNull()
  })
})

describe('ctx.checkoutUrl', () => {
  const linkTool = defineStoreTool({
    name: 'show_link',
    description: 'Shows the checkout link of a cart.',
    input: z.object({}),
    handler: async ({ checkoutUrl }) => ({ link: checkoutUrl(cart) }),
  })

  function handlerWith(storefrontUrl: string | null, checkoutPath?: typeof resume) {
    const { client } = stubApi({ 'GET /store': { ...STORE_RECORD, storefront_url: storefrontUrl } })
    return createStoreMcpHandler({
      client,
      getCallerAddress: () => AGENT_IP,
      tools: [linkTool],
      checkoutPath,
    })
  }

  it("builds the link from the store record and the host's path, never the request's address", async () => {
    const result = await callTool(handlerWith('https://shop.example.test', resume), 'show_link')

    expect(result.result?.structuredContent).toEqual({
      link: 'https://shop.example.test/us/en/cart/resume?id=cart_abc123&token=tok+en%2F1',
    })
  })

  it('gives tools no link when the host passes no checkout path', async () => {
    const result = await callTool(handlerWith('https://shop.example.test'), 'show_link')

    expect(result.result?.structuredContent).toEqual({ link: null })
  })

  it.each(['checkoutPath', 'orderPath'])('refuses a %s that is not a function', (option) => {
    const { client } = stubApi()
    expect(() =>
      createStoreMcpHandler({
        client,
        getCallerAddress: () => AGENT_IP,
        [option]: '/cart/resume',
      }),
    ).toThrow(`${option} must be a function`)
  })
})
