import type { One } from 'drizzle-orm'

/**
 * One target of a polymorphic `belongs_to`. The condition is on the row that
 * holds the type, not on the target, so unlike in Rails a soft-deleted target is
 * returned; check its `deletedAt`.
 */
export function whenType<Relation extends One<string>>(
  relation: Relation,
  where: Record<string, string>,
) {
  return Object.assign(relation, { where, isFilterReversed: true })
}
