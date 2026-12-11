---
"@spree/dashboard": patch
---

Brought the admin screens in line with the dashboard UI rules. Buttons styled as links (certificate and payout invoice downloads, the "Manage payment methods" action) are ghost buttons. Text links use the link style with a hover underline and focus ring. Card separators use the subtle border, and lists of rows inside cards (delivery methods, publishing channels, upgrade steps, seller onboarding requirements, tracking numbers, payment methods) are divided Item lists. Discarding an order change, disabling a webhook endpoint and deleting a category now ask first. Destructive confirms name the record they act on and say when a change takes effect immediately. Deactivating or unscheduling a price list no longer discards unsaved edits on the page, and switching between price lists or catalogs always loads the one opened. A webhook endpoint disabled by hand shows as Disabled, not Auto-disabled.
