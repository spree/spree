---
"@spree/dashboard-core": minor
---

The import wizard shows the platform export it detected (such as a Shopify products export) with a **File format** picker, asks for the options the file cannot carry (such as its currency), and says when the mapping was carried over from an earlier import. A new **Review** step shows the whole-file check before anything is written: new and existing records, problems, a sample record, and the **Notify integrations about imported records** and **Update existing records** switches. A panel's `imports` client opts in with the optional `update` and `presets` methods; without them the wizard starts the import from the mapping as before. Adds `useUpdateImport`, `useImportPresets` and `canUpdateImport`.
