import { isObject } from '../json'
import { apiError, REQUEST_TIMEOUT_MS, readBody, TIMED_OUT, TOO_LARGE } from './handler'
import * as ucp from './ucp'

/** Room for an order of a few thousand lines, unlike an agent's own requests. */
const MAX_ORDER_BYTES = 1_048_576

/**
 * The answer for `POST /mcp/orders`, which the store's API calls before it
 * reports an order to the agent it began in: the Store API order it sends,
 * as a UCP order. The API then signs that order and posts it to the agent.
 *
 * It reads nothing and keeps nothing. A caller only gets its own order back
 * in another shape, so the route needs no key.
 */
export async function serveUcpOrder(request: Request): Promise<Response> {
  if (request.method !== 'POST')
    return new Response(null, { status: 405, headers: { Allow: 'POST' } })

  const deadline = AbortSignal.any([request.signal, AbortSignal.timeout(REQUEST_TIMEOUT_MS)])
  const body = await readBody(request, MAX_ORDER_BYTES, deadline)
  if (body === TOO_LARGE) return apiError(413, 'request_too_large', 'Request body too large')
  if (body === TIMED_OUT)
    return apiError(408, 'request_timeout', 'The request body took too long to arrive.')

  let payload: unknown
  try {
    payload = JSON.parse(new TextDecoder().decode(body))
  } catch {
    return apiError(400, 'invalid_request', 'The body is not JSON.')
  }
  if (
    !isObject(payload) ||
    typeof payload.id !== 'string' ||
    typeof payload.permalink_url !== 'string' ||
    !isObject(payload.order)
  ) {
    return apiError(400, 'invalid_request', 'Send an id, a permalink_url and an order.')
  }

  try {
    return Response.json(
      ucp.order(payload.order, { id: payload.id, permalinkUrl: payload.permalink_url }),
    )
  } catch {
    // Only a value the Store API never sends, such as an object for a name.
    return apiError(400, 'invalid_request', 'The order is not a Store API order.')
  }
}
