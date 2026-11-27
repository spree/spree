import type {
  RequestOptions as CoreRequestOptions,
  InternalRequestOptions,
  RequestFn,
} from '@spree/sdk-core'

export interface RequestOptions extends CoreRequestOptions {
  /**
   * The shopper's IP address, sent as X-Spree-Buyer-IP so Store API rate limits count each shopper
   * separately. Only honored for a publishable key marked as server-side; use it only from a server.
   */
  buyerIp?: string
}

/** Sends `buyerIp` as its header, so extensions sharing the request function get it too. */
export function withBuyerIp(request: RequestFn): RequestFn {
  return (method, path, options) => {
    const { buyerIp, ...rest } = (options ?? {}) as InternalRequestOptions & RequestOptions
    if (!buyerIp) return request(method, path, rest)

    return request(method, path, {
      ...rest,
      headers: { ...rest.headers, 'x-spree-buyer-ip': buyerIp },
    })
  }
}
