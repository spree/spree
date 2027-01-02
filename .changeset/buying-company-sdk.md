---
"@spree/sdk": minor
---

A request can name the company a signed-in customer buys for: pass `company: 'comp_…'` with the request, set it when you create the client, or call `client.setCompany()`. Products, filters, prices, price breaks, quantity rules and wishlists then follow that company, also for a customer who buys for several. A company the customer may not buy for is refused with `company_not_permitted`, and one that can't trade now with `company_not_active`. A cart keeps the company it names.
