---
"@spree/sdk": patch
---

A variant has `price_breaks`: what a signed-in company buyer pays per unit for larger quantities, each with `min_quantity`, `amount` and `currency`. Ask for it with `expand: ['variants.price_breaks']`. It is `null` for guests and for customers who don't buy for one active company, and empty when the price does not change with quantity.
