import type { Json } from '../../json'
import { compact, isObject } from '../../json'
import type { StoreOperations } from '../store'
import type { UcpMessage } from '../ucp'
import { contextValue } from './input'
import type { JsonSchema } from './tool'

// What an agent may send beside the lines of a cart or checkout: who the
// buyer is, where it goes, how it is delivered, and discount codes.

type CartUpdate = Parameters<StoreOperations['carts']['update']>[1]
type Address = NonNullable<CartUpdate['shipping_address']>
type DeliveryChoice = NonNullable<CartUpdate['fulfillments']>[number]

const text = (description: string): JsonSchema => ({ type: 'string', description })

export const BUYER_SCHEMA: JsonSchema = {
  type: 'object',
  description:
    'The buyer. Their name and phone number are kept with the shipping address, so they are saved only when one is sent.',
  properties: {
    email: { type: 'string', format: 'email' },
    first_name: { type: 'string' },
    last_name: { type: 'string' },
    phone_number: { type: 'string' },
  },
}

export const DISCOUNTS_SCHEMA: JsonSchema = {
  type: 'object',
  description:
    'Discount codes. codes is the whole list: a code left out is removed, and [] removes them all. Leave discounts out to keep the codes as they are.',
  properties: { codes: { type: 'array', items: { type: 'string' } } },
}

export const FULFILLMENT_SCHEMA: JsonSchema = {
  type: 'object',
  description:
    'Delivery, as one method of type shipping. First send the address in destinations. The answer then lists groups (parcels), each with options and their prices: choose one by sending the group id with selected_option_id. Always use the ids of the latest answer. Leave fulfillment out to keep what is saved.',
  properties: {
    methods: {
      type: 'array',
      maxItems: 1,
      items: {
        type: 'object',
        properties: {
          id: { type: 'string' },
          type: { type: 'string', enum: ['shipping'] },
          line_item_ids: { type: 'array', items: { type: 'string' } },
          destinations: {
            type: 'array',
            items: {
              type: 'object',
              properties: {
                id: { type: 'string' },
                type: { type: 'string', enum: ['shipping_address'] },
                first_name: { type: 'string' },
                last_name: { type: 'string' },
                street_address: { type: 'string' },
                extended_address: text('Apartment, suite or floor.'),
                address_locality: text('City.'),
                address_region: text('State or province: its code, such as "CA", or its name.'),
                postal_code: { type: 'string' },
                address_country: text('ISO 3166-1 alpha-2 code, such as "US".'),
                phone_number: { type: 'string' },
              },
            },
          },
          selected_destination_id: { type: 'string' },
          groups: {
            type: 'array',
            items: {
              type: 'object',
              properties: { id: { type: 'string' }, selected_option_id: { type: 'string' } },
              required: ['id'],
            },
          },
        },
      },
    },
  },
}

export interface CartDetails {
  email?: string
  address?: Address
  /** Where the address is, which decides the market before the context does. */
  country?: string
  choices?: DeliveryChoice[]
  codes?: string[]
  /** What was sent and not saved. */
  messages: UcpMessage[]
}

/** A detail the tool cannot use, with where it is. */
export class DetailRefused extends Error {
  constructor(
    readonly path: string,
    message: string,
  ) {
    super(message)
  }
}

/** Reads the details of a cart or checkout payload. Throws DetailRefused for one of the wrong shape. */
export function readDetails(payload: Json, kind: 'cart' | 'checkout'): CartDetails {
  const buyer = objectAt(payload.buyer, '$.buyer')
  const messages: UcpMessage[] = []
  const details: CartDetails = compact({
    email: textAt(buyer?.email, '$.buyer.email'),
    codes: readCodes(objectAt(payload.discounts, '$.discounts')),
    messages,
  }) as unknown as CartDetails

  if (kind === 'checkout') {
    Object.assign(
      details,
      readFulfillment(objectAt(payload.fulfillment, '$.fulfillment'), buyer, messages),
    )
  } else if (payload.fulfillment != null) {
    messages.push(
      notApplied(
        'fulfillment was not saved: a cart has no delivery. Send it to create_checkout or update_checkout.',
      ),
    )
  }
  if (!details.address && (buyer?.first_name || buyer?.last_name || buyer?.phone_number)) {
    messages.push(
      notApplied(
        "The buyer's name and phone number were not saved: they are kept with the shipping address, so send them together with it.",
      ),
    )
  }
  if (payload.payment != null) {
    messages.push(
      notApplied(
        'payment was not saved. Send it to complete_checkout once the checkout is ready_for_complete.',
      ),
    )
  }
  return details
}

export function notApplied(content: string): UcpMessage {
  return { type: 'info', code: 'not_applied', content }
}

function readCodes(discounts: Json | undefined): string[] | undefined {
  if (discounts?.codes == null) return undefined
  if (!Array.isArray(discounts.codes) || discounts.codes.some((code) => typeof code !== 'string')) {
    throw new DetailRefused('$.discounts.codes', 'codes is a list of discount codes, as text.')
  }
  return discounts.codes
}

function readFulfillment(
  fulfillment: Json | undefined,
  buyer: Json | undefined,
  messages: UcpMessage[],
): Partial<CartDetails> {
  if (fulfillment?.methods == null) return {}
  const path = '$.fulfillment.methods'
  const methods = objectsAt(fulfillment.methods, path)
  if (methods.length > 1) {
    throw new DetailRefused(
      path,
      'A checkout here ships everything to one address. Send one method of type shipping.',
    )
  }
  const [method] = methods
  if (!method) return {}
  if (method.type != null && method.type !== 'shipping') {
    throw new DetailRefused(
      `${path}[0].type`,
      'Only the shipping method is offered here. Other ways to receive the order are among the options of its groups.',
    )
  }

  const destinations = objectsAt(method.destinations ?? [], `${path}[0].destinations`)
  const selected = method.selected_destination_id
  const index = Math.max(
    0,
    destinations.findIndex((destination) => selected != null && destination.id === selected),
  )
  const address = destinations[index]
    ? readAddress(destinations[index], buyer, `${path}[0].destinations[${index}]`)
    : undefined
  if (destinations.length > 1) {
    messages.push(
      notApplied('Only one destination was saved: a checkout here ships to one address.'),
    )
  }

  const choices = objectsAt(method.groups ?? [], `${path}[0].groups`).flatMap((group, position) => {
    if (group.selected_option_id == null) return []
    const at = `${path}[0].groups[${position}]`
    const id = textAt(group.id, `${at}.id`)
    const rate = textAt(group.selected_option_id, `${at}.selected_option_id`)
    if (!id || !rate) throw new DetailRefused(at, 'Send the group id with its selected_option_id.')
    return [{ id, selected_delivery_rate_id: rate }]
  })

  return compact({
    address,
    country: address?.country_code,
    choices: choices.length > 0 ? choices : undefined,
  })
}

/**
 * A UCP destination as a Store API address. Every field of the place is sent,
 * a missing one as blank: the Store API edits the address a cart has, so one
 * left out would keep what the last address said. That is what a missing name
 * or phone number should do, since the buyer is still the same. Undefined for
 * a destination that only names the address already saved.
 */
function readAddress(
  destination: Json,
  buyer: Json | undefined,
  path: string,
): Address | undefined {
  const field = (name: string) => textAt(destination[name], `${path}.${name}`)
  const located = [
    'street_address',
    'extended_address',
    'address_locality',
    'address_region',
    'postal_code',
    'address_country',
  ].some(field)
  if (!located) return undefined

  const region = field('address_region') ?? ''
  const isCode = /^[A-Za-z0-9]{1,3}$/.test(region)
  const country = contextValue(destination.address_country) ?? ''
  return {
    ...compact({
      first_name: field('first_name') ?? textAt(buyer?.first_name, '$.buyer.first_name'),
      last_name: field('last_name') ?? textAt(buyer?.last_name, '$.buyer.last_name'),
      phone: field('phone_number') ?? textAt(buyer?.phone_number, '$.buyer.phone_number'),
    }),
    address1: field('street_address') ?? '',
    address2: field('extended_address') ?? '',
    city: field('address_locality') ?? '',
    postal_code: field('postal_code') ?? '',
    state_code: isCode ? region : '',
    state_name: isCode ? '' : region,
    country_code: (country.length === 2
      ? country.toUpperCase()
      : country) as Address['country_code'],
  }
}

const ADDRESS_FIELDS: Record<string, string> = {
  first_name: 'first_name',
  last_name: 'last_name',
  phone: 'phone_number',
  address1: 'street_address',
  address2: 'extended_address',
  city: 'address_locality',
  postal_code: 'postal_code',
  state: 'address_region',
  state_code: 'address_region',
  country: 'address_country',
  country_code: 'address_country',
}

/** Where the field the Store API refused is in a UCP cart or checkout, when it names one. */
export function refusedPath(field: string): string | undefined {
  if (field === 'email') return '$.buyer.email'
  if (field === 'discount_codes') return '$.discounts.codes'
  if (field === 'fulfillments') return '$.fulfillment.methods[0].groups'
  const [owner, name] = field.split('.')
  if (owner !== 'ship_address' && owner !== 'shipping_address') return undefined
  const destination = '$.fulfillment.methods[0].destinations[0]'
  return name && ADDRESS_FIELDS[name] ? `${destination}.${ADDRESS_FIELDS[name]}` : destination
}

function objectAt(value: unknown, path: string): Json | undefined {
  if (value == null) return undefined
  if (!isObject(value)) throw new DetailRefused(path, 'This must be an object.')
  return value
}

function objectsAt(value: unknown, path: string): Json[] {
  if (!Array.isArray(value) || !value.every(isObject)) {
    throw new DetailRefused(path, 'This must be a list of objects.')
  }
  return value
}

function textAt(value: unknown, path: string): string | undefined {
  if (value == null) return undefined
  if (typeof value !== 'string') throw new DetailRefused(path, 'This must be text.')
  return value.trim() || undefined
}
