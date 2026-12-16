/**
 * Whether an order is history an import brought over from another platform.
 *
 * Such an order can be refunded, canceled and shipped, and take notes and
 * tags; returns, exchanges, claims, edits, invoices and a resent confirmation
 * are refused by the API, so the order page hides them rather than offering
 * actions that would fail.
 */
export function isImportedOrder(order: { imported?: boolean | null }): boolean {
  return order.imported === true
}
