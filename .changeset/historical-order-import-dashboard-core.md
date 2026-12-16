---
"@spree/dashboard-core": minor
---

The import wizard maps an orders import's payment providers to payment methods, or to record only, with optional default channel and market, and blocks starting until every provider is decided. A completed import the server marks `revertable` offers **Revert import**, polls while it is `reverting` and lists what a revert kept. A panel enables these by adding `revert` and `orderImportChoices` to its `imports` client; `ImportWizardDialog` takes `renderResults` for content under a completed import. `OrderDocumentsCard` takes `invoicing={false}` to leave out the Invoices section.
