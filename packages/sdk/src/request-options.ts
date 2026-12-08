import type {
  RequestOptions as CoreRequestOptions,
  ExtensionContext,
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

/** The Store client's request function, which also takes `buyerIp`. */
export type StoreRequestFn = <T>(
  method: string,
  path: string,
  options?: InternalRequestOptions & RequestOptions,
) => Promise<T>

/** What a Store extension is built with: the client's request function, which takes `buyerIp`. */
export interface StoreExtensionContext extends Omit<ExtensionContext, 'request'> {
  request: StoreRequestFn
}

/** Sends `buyerIp` as its header, so extensions sharing the request function get it too. */
export function withBuyerIp(request: RequestFn): StoreRequestFn {
  return (method, path, options) => {
    const { buyerIp, ...rest } = options ?? {}
    if (!buyerIp) return request(method, path, rest)

    // Drop any copy of the header in another case, which fetch would join into a list.
    const headers = Object.fromEntries(
      Object.entries(rest.headers ?? {}).filter(
        ([name]) => name.toLowerCase() !== 'x-spree-buyer-ip',
      ),
    )
    return request(method, path, {
      ...rest,
      headers: { ...headers, 'x-spree-buyer-ip': buyerIp },
    })
  }
}
