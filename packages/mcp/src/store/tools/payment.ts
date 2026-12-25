import { createHash } from 'node:crypto'
import type { Json } from '../../json'
import { isObject } from '../../json'
import type { StoreOperations } from '../store'
import type { CartCredentials } from '../storefront-link'
import type { NextStep, PaymentHandlers, UcpMessage } from '../ucp'
import * as ucp from '../ucp'
import { refusalFor } from './tool'

// Paying for a checkout and placing its order. One rule runs through it: once
// a payment may have been taken, no answer says that it was not.

const INSTRUMENTS = '$.payment.instruments'

export interface Payment {
  paymentMethodId: string
  /** The UCP instrument as the agent sent it. Its credential is never put in an answer or a log. */
  instrument: Json
}

export type Attempt =
  /** What the cart became: an order, or an order group. */
  | { placed: Json }
  /** Where the checkout stands instead. */
  | { outcome: NextStep }
  /** The Store API's refusal of a call that took no payment. */
  | { refused: unknown }

/** The one instrument to pay with, or a message naming what is wrong with what was sent. */
export function readPayment(
  json: Json,
  handlers: PaymentHandlers,
  payload: unknown,
): Payment | { problem: UcpMessage } {
  const payment = isObject(payload) && isObject(payload.payment) ? payload.payment : {}
  const instruments = Array.isArray(payment.instruments) ? payment.instruments : []
  const [instrument] = instruments
  if (instruments.length !== 1 || !isObject(instrument)) {
    return problem('Pay with exactly one instrument, in payment.instruments.', INSTRUMENTS)
  }

  const path = `${INSTRUMENTS}[0]`
  const handler = ucp.findHandler(handlers, instrument.handler_id)
  const paymentMethodId = handler && ucp.handlerPaymentMethod(json, handler.id)
  if (!handler || !paymentMethodId) {
    const content = "handler_id must be the id of one of this checkout's ucp.payment_handlers."
    return problem(content, `${path}.handler_id`)
  }
  if (typeof instrument.type !== 'string' || !ucp.takesInstrument(handler, instrument.type)) {
    const content = "The type must be one of the handler's available_instruments."
    return problem(content, `${path}.type`)
  }
  if (!isObject(instrument.credential)) {
    const content = "The instrument needs a credential, as the handler's specification describes."
    return problem(content, `${path}.credential`)
  }
  return { paymentMethodId, instrument }
}

/**
 * Pays, then places the order. The Store API binds an idempotency key to one
 * call, so each call gets its own, made from the agent's: repeating the whole
 * attempt reads back what was done and carries on from there.
 *
 * @param payment - undefined for a cart that owes nothing
 */
export async function payAndPlace(
  store: StoreOperations,
  cart: CartCredentials,
  payment: Payment | undefined,
  { idempotencyKey, hasWebCheckout }: { idempotencyKey: string; hasWebCheckout: boolean },
): Promise<Attempt> {
  const keyFor = (call: string) =>
    createHash('sha256')
      .update(JSON.stringify([call, idempotencyKey]))
      .digest('hex')

  if (payment) {
    const stopped = await pay(store, cart, payment, keyFor, hasWebCheckout)
    if (stopped) return stopped
  }

  try {
    return { placed: (await store.carts.complete(cart, keyFor('complete'))) as unknown as Json }
  } catch (caught) {
    const { code } = refusalFor(caught)
    if (code === 'payment_returned') {
      const content =
        'The order could not be placed, so the payment is being returned to the buyer. Read the checkout with get_checkout to see what to change before paying again.'
      return incomplete(failed(content))
    }
    return payment || isUnsettled(caught) ? inProgress() : { refused: caught }
  }
}

/** Charges the instrument. Answers undefined once the payment is taken. */
async function pay(
  store: StoreOperations,
  cart: CartCredentials,
  { paymentMethodId, instrument }: Payment,
  keyFor: (call: string) => string,
  hasWebCheckout: boolean,
): Promise<Attempt | undefined> {
  let session: { id: string; status: string }
  try {
    session = await store.carts.paymentSessions.create(
      cart,
      { payment_method_id: paymentMethodId, external_data: { agent_instrument: instrument } },
      keyFor('pay'),
    )
  } catch (caught) {
    return isUnsettled(caught) ? inProgress() : { refused: caught }
  }

  // A decline is known at once. Anything else is settled by the second call.
  if (session.status !== 'failed') {
    try {
      const id = session.id
      session = await store.carts.paymentSessions.complete(cart, id, keyFor('settle'))
    } catch {
      return inProgress()
    }
  }

  switch (session.status) {
    case 'completed':
      return undefined
    case 'processing':
      return inProgress()
    case 'pending': {
      if (!hasWebCheckout) {
        const content =
          'This payment needs a step from the buyer that cannot be taken here, and the store has no web checkout. Pay with another instrument.'
        return incomplete(failed(content))
      }
      const content =
        "The payment needs the buyer to confirm it, such as with 3D Secure. Give them continue_url to pay on the store's own checkout."
      return {
        outcome: {
          status: 'requires_escalation',
          messages: [
            {
              type: 'error',
              code: 'payment_action_required',
              content,
              severity: 'requires_buyer_input',
            },
          ],
        },
      }
    }
    default:
      return incomplete(
        failed(
          'The payment was declined and nothing was charged. Send another instrument, with a new idempotency key.',
        ),
      )
  }
}

/**
 * Whether a failed call may still have done its work, or is doing it now: no
 * answer came, the store broke down on the way, or the same call or another
 * attempt holds the cart. A Store API 429 did nothing.
 */
function isUnsettled(caught: unknown): boolean {
  const { status, code } = refusalFor(caught)
  if (status === undefined || status >= 500) return true
  return code === 'completion_in_progress' || code === 'idempotency_key_in_progress'
}

function inProgress(): Attempt {
  return { outcome: { status: 'complete_in_progress', messages: [ucp.paymentInProgress()] } }
}

function incomplete(message: UcpMessage): Attempt {
  return { outcome: { status: 'incomplete', messages: [message] } }
}

function problem(content: string, path: string): { problem: UcpMessage } {
  return { problem: failed(content, path) }
}

/** The specification's code for a payment that did not go through. */
export function failed(content: string, path = INSTRUMENTS): UcpMessage {
  return { type: 'error', code: 'payment_failed', content, severity: 'recoverable', path }
}
