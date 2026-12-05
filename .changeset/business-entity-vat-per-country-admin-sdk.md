---
"@spree/admin-sdk": minor
---

A business entity's `tax_identifiers` can hold several `eu_vat` numbers, one per country, for a company registered for VAT in more than one EU country: `client.businessEntities.update(id, { tax_identifiers: [{ kind: 'eu_vat', value: 'DE811907980' }, { kind: 'eu_vat', value: 'PL5252344078' }] })`. Every admin `TaxIdentifier` now has a read-only `country_code`, the country that issued the number (`GR` for an `EL` number, `GB` for `XI`, `null` for a kind whose numbers name no country). An `Invoice` now has `issuer_tax_identifiers`, the issuer tax numbers a generated document printed (`null` for an upload).
