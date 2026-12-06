---
"@spree/dashboard-ui": minor
---

Added `PaymentIcon`, the mark of a card brand, wallet or other way to pay (`visa`, `apple_pay`, `klarna`, `ideal` and about 60 more), drawn from `@tabler/payments-react` and loaded on first use. A name without a mark gets a plain tile with the icon you pass as `fallback`. `cardBrandLabel` and `walletLabel` name a card brand or a wallet as its owner writes it. `AddressBookList` and `AddressBookListRow` show an address book as list rows, beside the existing table.
