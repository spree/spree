---
"@spree/sdk": patch
---

Members of a company can manage its tax numbers: `client.companies.taxIdentifiers` lists, gets, sets and deletes them, one per kind. `client.companies.create()` and the `company` of `client.customers.create()` accept `tax_identifiers`. `client.taxIdentifierKinds.list()` names the kinds a form can offer. For a company's cart, creating or updating a payment session can fail with `cart_changed` when the total moved: show the new total and ask again.
