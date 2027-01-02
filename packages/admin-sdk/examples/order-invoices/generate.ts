import { createAdminClient } from '@spree/admin-sdk'

const client = createAdminClient({
  baseUrl: 'https://your-store.com',
  secretKey: 'sk_xxx',
})

// region:example
// A receipt or an invoice, by buyer type
const invoice = await client.orders.invoices.generate('or_UkLWZg9DAJ')

// A credit note for part of the order
const creditNote = await client.orders.invoices.generate('or_UkLWZg9DAJ', {
  kind: 'credit_note',
  amount: '25.00',
})

// endregion:example

export { creditNote, invoice }
