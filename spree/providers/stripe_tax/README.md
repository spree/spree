# Spree Stripe Tax

Quotes sales tax, VAT and GST with [Stripe Tax](https://docs.stripe.com/tax) and writes ordinary Spree tax lines.

The gem does not record the sale with Stripe. Stripe files nothing. The merchant files and pays the tax. A market chooses the engine, the same way it chooses Avalara or Spree's own rates. Connecting the integration does not turn Stripe Tax on for every market.

The key is a restricted secret key on this integration, one per store. It is not read from a Stripe payment method, and the store does not need `spree_stripe`. An order that ships from two locations is quoted once per location. A certificate that covers the destination is sent as `customer_exempt`.

See [Stripe Tax in the Spree docs](https://spreecommerce.org/docs/integrations/tax/stripe-tax).

## Development

The suite makes no network calls. Specs that assert what Stripe returns are backed by VCR cassettes recorded against a test account. A missing cassette fails its spec. Never hand-author one.

To record:

```bash
cd spree/providers/stripe_tax
STRIPE_TAX_API_KEY=rk_test_… VCR_RECORD_MODE=new_episodes bundle exec rspec spec/integration
```

The key is a restricted test key: Tax Calculations and Transactions write, Tax Registrations read, and Quotes read. Everything else is none. Stripe Tax has to be switched on for that test account. The key decides test or live, so there is no sandbox switch. The Authorization header and any `rk_` or `sk_` token are filtered out of the cassette. Addresses are left as the example sent them.

Commit, void and refund are not recorded. This gem does not call them.
