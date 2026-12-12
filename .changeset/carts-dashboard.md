---
"@spree/dashboard": minor
---

Added **Orders → Carts**: carts shoppers started but have not checked out, newest first, with their email, name, status (Active or Abandoned), when they were started and last changed, item count and total. A cart is abandoned once it has not changed for the store's abandoned-cart window, as the reports count it. Filter by status, and by contact: **With email** keeps the carts a merchant can follow up, including signed-in customers whose cart has no email of its own. A customer's email links to the customer. **Export** downloads the carts as a CSV file.
