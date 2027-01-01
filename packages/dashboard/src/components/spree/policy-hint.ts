/** The policies every store starts with, blank, by the slug an English store gives them. */
const HINTS: Record<string, string> = {
  'terms-of-service': 'terms',
  'privacy-policy': 'privacy',
  'returns-policy': 'returns',
  'shipping-policy': 'shipping',
}

/** Translation key of what to write in a policy. One Spree does not know gets general advice. */
export function policyHintKey(slug: string | undefined): string {
  return `admin.policies.hints.${HINTS[slug ?? ''] ?? 'other'}`
}
