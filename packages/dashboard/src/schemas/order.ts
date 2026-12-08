import type { LineItem, OrderChangeCreateParams, OrderUpdateParams } from '@spree/admin-sdk'
import { FEE_KINDS, isDecimalString, multiplyMoney, subsetOf, sumMoney } from '@spree/core'
import {
  currencyCodeSchema,
  fulfilledQuantities,
  type GroupableFulfillment,
  i18n,
  storedLocaleCodeSchema,
} from '@spree/dashboard-core'
import { z } from 'zod/v4'

/**
 * New-order form schema. The "customer OR email" rule is enforced at the
 * page level rather than in this schema because `customer` lives outside
 * the RHF state (it's a domain object held in `useState` for the resource
 * combobox). See `routes/_authenticated/$storeId/orders/new.tsx` for the
 * combined `canSubmit` check.
 *
 * Per-attribute server validation (line items, customer reachability, etc.)
 * comes back as a 422 and gets routed through `mapSpreeErrorsToForm`.
 */
export const newOrderFormSchema = z.object({
  email: z
    .string()
    .email({ error: () => i18n.t('admin.validation.invalid_email') })
    .or(z.literal('')),
  customer_note: z.string(),
  internal_note: z.string(),
  // The buyer's own purchase-order reference — a PO arriving by email and
  // keyed in is this form plus this field.
  po_number: z.string(),
  coupon_code: z.string(),
  // Empty string = "use store default" (resolved server-side via
  // Order#ensure_channel_presence).
  channel_id: z.string(),
  // Empty strings fall back to the store's default market, the market's
  // currency and its default language. A market has exactly one currency.
  market_id: z.string(),
  currency: currencyCodeSchema.or(z.literal('')),
  locale: storedLocaleCodeSchema.or(z.literal('')),
})

export type NewOrderFormValues = z.infer<typeof newOrderFormSchema>

/**
 * Cancelling an order. The reason is an id from the store's own cancellation
 * vocabulary, and an empty string means the merchant gave none.
 */
export const NEW_ORDER_DEFAULTS: NewOrderFormValues = {
  email: '',
  customer_note: '',
  internal_note: '',
  po_number: '',
  coupon_code: '',
  channel_id: '',
  market_id: '',
  currency: '',
  locale: '',
}

/**
 * Fee kinds offered when adding a manual fee to an order. `exchange` is left
 * out: Spree writes it itself, so it is labelled on the order but never offered.
 */
export const MANUAL_FEE_KINDS = subsetOf(FEE_KINDS, [
  'surcharge',
  'handling',
  'gift_wrap',
  'cod',
  'payment',
  'duty',
])

/**
 * One row of the order edit table. Everything here is a primitive on purpose:
 * embedding an SDK entity would make react-hook-form's `Path<T>` walk the whole
 * order graph (see packages/AGENTS.md), so the display columns are copied in flat.
 *
 * `removed` and `added` are staging flags — they say what the merchant has
 * asked for, not what the server holds. Nothing leaves the browser until Save.
 */
export const orderEditItemSchema = z
  .object({
    variant_id: z.string(),
    /** The saved line this row edits; null for a staged addition. */
    line_item_id: z.string().nullable(),
    quantity: z
      .number()
      .int()
      .min(1, {
        error: () =>
          i18n.t('admin.validation.positive_number', {
            field: i18n.t('admin.fields.quantity.label'),
          }),
      }),
    removed: z.boolean(),
    /** True for rows the picker staged that the order does not have yet. */
    added: z.boolean(),
    /** Quantity the server currently holds; 0 for staged additions. */
    saved_quantity: z.number().int(),
    /** Units already shipped in fulfilled fulfillments; 0 for staged additions. */
    fulfilled_quantity: z.number().int(),
    /** Editable on drafts; a change stamps `price_source: 'manual'`. Format
     * checked in the refinement below, so a removed row is not held up. */
    price: z.string(),
    /** Price the server currently holds; the initial catalog price for staged additions. */
    saved_price: z.string(),
    /** Provenance from the server; 'manual' marks a negotiated line. */
    price_source: z.string().nullable(),
    /** Base catalog price, for previewing a revert. Indicative: the revert
     * re-prices through the resolver. */
    catalog_price: z.string().nullable(),
    /** Staged "reset to catalog price" — sends `price: null` on save. */
    revert_price: z.boolean(),
    name: z.string(),
    options_text: z.string(),
    thumbnail_url: z.string().nullable(),
    /** The line's saved total; null for a line added in this edit. */
    total: z.string().nullable(),
  })
  .superRefine((item, ctx) => {
    // Neither case sends a price, so refusing the form over one would block a
    // legitimate removal.
    if (
      !item.removed &&
      !item.revert_price &&
      !(isDecimalString(item.price) && !item.price.startsWith('-'))
    ) {
      ctx.addIssue({
        code: 'custom',
        path: ['price'],
        message: i18n.t('admin.orders.edit.validation.invalid_price'),
      })
    }

    // Shipped units are physical fact: a row can neither be struck out nor
    // set below what already left the warehouse. Removal counts as zero, so
    // one rule covers both edits.
    const effectiveQuantity = item.removed ? 0 : item.quantity

    if (effectiveQuantity < item.fulfilled_quantity) {
      ctx.addIssue({
        code: 'custom',
        path: ['quantity'],
        message: i18n.t('admin.orders.edit.validation.below_fulfilled', {
          count: item.fulfilled_quantity,
        }),
      })
    }
  })

export type OrderEditItemValues = z.infer<typeof orderEditItemSchema>

export const orderEditFormSchema = z.object({
  items: z.array(orderEditItemSchema),
})

export type OrderEditFormValues = z.infer<typeof orderEditFormSchema>

/** Builds the staged row for a line item the order already carries. */
export function lineItemToEditRow(item: LineItem, fulfilledQuantity = 0): OrderEditItemValues {
  return {
    variant_id: item.variant_id,
    line_item_id: item.id,
    quantity: item.quantity,
    removed: false,
    added: false,
    saved_quantity: item.quantity,
    fulfilled_quantity: fulfilledQuantity,
    price: item.price,
    saved_price: item.price,
    price_source: item.price_source ?? null,
    catalog_price: item.catalog_price ?? null,
    revert_price: false,
    name: item.name,
    options_text: item.options_text ?? '',
    thumbnail_url: item.thumbnail_url,
    total: item.total,
  }
}

export function orderToEditForm(
  items: LineItem[],
  fulfillments: GroupableFulfillment[] = [],
): OrderEditFormValues {
  const fulfilled = fulfilledQuantities(fulfillments)

  return { items: items.map((item) => lineItemToEditRow(item, fulfilled.get(item.id) ?? 0)) }
}

/** The price a row lands on once saved, or null when it cannot be known. */
export function projectedPrice(item: OrderEditItemValues): string | null {
  const source = item.revert_price ? item.catalog_price : item.price
  return isDecimalString(source) ? source : null
}

/** What the line costs after saving; null propagates so a total is never partial. */
export function projectedLineTotal(item: OrderEditItemValues): string | null {
  if (item.removed) return '0'

  const price = projectedPrice(item)
  return price === null || !Number.isInteger(item.quantity)
    ? null
    : multiplyMoney(price, item.quantity)
}

/** Projected item subtotal; null if any row is unprojectable. */
export function projectedSubtotal(items: OrderEditItemValues[]): string | null {
  const totals = items.map(projectedLineTotal)
  return totals.includes(null) ? null : sumMoney(totals)
}

export type OrderItemsPayload = NonNullable<OrderUpdateParams['items']>

/**
 * Reduces staged rows to the `items` upsert the Admin API expects: untouched
 * rows are omitted, removals become `quantity: 0`, and a row staged then
 * unstaged contributes nothing.
 */
export function buildOrderItemsPayload(items: OrderEditItemValues[]): OrderItemsPayload {
  const payload: OrderItemsPayload = []

  for (const item of items) {
    if (item.removed) {
      if (!item.added) payload.push({ variant_id: item.variant_id, quantity: 0 })
      continue
    }

    // An untouched price is omitted so the server does not read "unchanged"
    // as "negotiated at this amount".
    const priceChange = item.revert_price
      ? { price: null }
      : item.price !== item.saved_price
        ? { price: item.price }
        : undefined

    if (item.added || item.quantity !== item.saved_quantity || priceChange) {
      payload.push({ variant_id: item.variant_id, quantity: item.quantity, ...priceChange })
    }
  }

  return payload
}

export type OrderChangeActions = OrderChangeCreateParams['actions']

/**
 * Reduces staged rows to the actions of an order change, for a placed order:
 * a removal names the saved line, an addition the variant, a quantity edit
 * the line and its new quantity. Untouched rows, and rows staged then
 * unstaged, contribute nothing. Prices are not editable after placement, so
 * no action carries one.
 */
export function buildOrderChangeActions(items: OrderEditItemValues[]): OrderChangeActions {
  const actions: OrderChangeActions = []

  for (const item of items) {
    if (item.added) {
      if (!item.removed)
        actions.push({ kind: 'add_item', variant_id: item.variant_id, quantity: item.quantity })
    } else if (item.line_item_id && item.removed) {
      actions.push({ kind: 'remove_item', line_item_id: item.line_item_id })
    } else if (item.line_item_id && item.quantity !== item.saved_quantity) {
      actions.push({
        kind: 'update_item',
        line_item_id: item.line_item_id,
        quantity: item.quantity,
      })
    }
  }

  return actions
}

/** What a purchase order plausibly arrives as — mirrors the server allowlist. */
export const PO_DOCUMENT_ACCEPT = [
  'application/pdf',
  'image/jpeg',
  'image/png',
  'image/heic',
  'image/webp',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.oasis.opendocument.spreadsheet',
  'text/csv',
  '.csv',
].join(',')
