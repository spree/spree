---
"@spree/dashboard": minor
---

Added storefront sync to the Storefront & checkout settings page. Saving the storefront URL turns it on: the dashboard connects the storefront so it clears its cache when products, collections, categories, sellers or store details change, checks that the storefront answers, and shows the sync key the storefront needs once. When the storefront URL changes, sync moves with it and keeps its key. The status says in plain words whether sync works and what to do when it does not. It runs on the storefront endpoint of the Admin API, so an AI assistant can set it up too.
