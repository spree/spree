import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({
  baseUrl: 'https://your-store.com',
  jwtToken: 'eyJhbGciOi...',
  sellerId: 'sel_UkLWZg9DAJ',
})

// region:example
// The file is served through the API, so fetch it with the seller's
// credentials, then drive the browser download from a Blob.
const { data: documents } = await client.orders.documents.list('or_UkLWZg9DAJ')
const orderDocument = documents[0]

if (orderDocument?.download_url) {
  const response = await fetch(`https://your-store.com${orderDocument.download_url}`, {
    headers: { Authorization: 'Bearer eyJhbGciOi...', 'X-Spree-Seller-Id': 'sel_UkLWZg9DAJ' },
  })
  if (!response.ok) throw new Error(`Download failed: ${response.status}`)

  const url = URL.createObjectURL(await response.blob())
  const link = Object.assign(document.createElement('a'), {
    href: url,
    download: orderDocument.file_filename ?? orderDocument.label,
  })
  link.click()
  URL.revokeObjectURL(url)
}
// endregion:example
