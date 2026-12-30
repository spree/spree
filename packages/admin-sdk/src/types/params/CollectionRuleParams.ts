// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type CollectionRuleParams = {
  /** Omit to create a new rule. */
  id?: string
  /** Wire shorthand for the rule kind, from the collection rule types endpoint. */
  type?: string
  /**
   * What the rule compares against: a prefixed id for the category, product type and seller types.
   */
  value?: string
  /**
   * The relation. Each rule type accepts the `match_policies` the rule types endpoint lists for it.
   */
  match_policy?: 'is_equal_to' | 'is_not_equal_to' | 'contains' | 'does_not_contain' | 'greater_than' | 'less_than' | 'starts_with' | 'ends_with'
  /**
   * Values for the settings schema of the rule type, from the rule types endpoint: the `currency` a
   * `price` or `sale` rule reads prices in, for one.
   */
  preferences?: Record<string, unknown>
}
