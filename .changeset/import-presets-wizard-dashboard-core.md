---
"@spree/dashboard-core": minor
---

The import sheet and the wizard have a **File format** picker for a platform export, such as a Shopify products export. The wizard asks for the options the file cannot carry (such as its currency), and says when the mapping was carried over from an earlier import. A new **Review** step shows the whole-file check before anything is written: new and existing records, problems, a sample record, and the **Notify integrations about imported records** and **Update existing records** switches. The notify switch shows only when the import reports `skip_events`, which the Seller API leaves out. A panel's `imports` client opts in with the optional `update` and `presets` methods; without them the wizard starts the import from the mapping as before. Adds `useUpdateImport`, `useImportPresets` and `canUpdateImport`.
