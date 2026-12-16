# @spree/seller-sdk

TypeScript client for the [Spree Commerce](https://spreecommerce.org) Seller API — the marketplace branch used by sellers to manage their own products, orders, fulfillments and payouts.

```bash
npm install @spree/seller-sdk
```

`@spree/seller-sdk` is released with Spree and carries its version: `@spree/seller-sdk@6.0.x` works with Spree 6.0.x.

## Usage

```ts
import { createSellerClient } from '@spree/seller-sdk'

const client = createSellerClient({ baseUrl: 'https://your-store.com' })

const { token } = await client.auth.login({ email: 'owner@example.com', password: '…' })
client.setToken(token)

// Who is signed in, and which sellers they may act for
const { user, sellers } = await client.me.get()
client.setSeller(sellers[0].id)

const products = await client.products.list()

// The signed-in person's own account: name, photo and panel language
await client.me.update({ first_name: 'Ada', selected_locale: 'de' })
```

`client.me()` — the form in 1.0.0-beta.1 and beta.2 — still works but is deprecated and logs a one-time warning; use `client.me.get()`.

Sellers authenticate against the Seller API (`/api/v3/seller/auth/*`), which issues its own token audience — a seller token is never an admin token.

## Documentation

- [Seller API reference](https://spreecommerce.org/docs/api-reference/seller-api/introduction) — endpoints, authentication, errors
- [Spree developer documentation](https://spreecommerce.org/docs)

## For AI coding agents

- [`AGENTS.md`](./AGENTS.md) in this package: what changed since Spree 4 and 5, old names and their replacements, and the conventions that cause most mistakes.
- The full docs offline in the `@spree/docs` package (`node_modules/@spree/docs/dist/`), or online through [llms.txt](https://spreecommerce.org/docs/llms.txt).
- The OpenAPI spec: [seller.yaml](https://spreecommerce.org/docs/api-reference/seller.yaml).

## License

MIT
