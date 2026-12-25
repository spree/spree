import type { AgenticShoppingStatus, AgentPaymentRequirement } from '@spree/admin-sdk'
import { Badge, ExternalLink, StatusBadge, StepIcon } from '@spree/dashboard-ui'
import i18n from 'i18next'
import { useTranslation } from 'react-i18next'

const KEY = 'admin.pages.settings.agentic_shopping'

export function GuideStatus({ status }: { status: AgenticShoppingStatus }) {
  const { t } = useTranslation()
  return <StatusBadge status={status} label={t(`${KEY}.status.${status}`)} />
}

/**
 * What a requirement says: the dashboard's words for its code, in this status
 * or in any, or the API's message for a code it has none for, such as one from
 * a provider gem.
 */
export function requirementText({ code, status, message }: AgentPaymentRequirement): string {
  const key = [`${code}_${status}`, code]
    .map((name) => `${KEY}.requirements.${name}`)
    .find((name) => i18n.exists(name))
  return key ? i18n.t(key, { message }) : message
}

/**
 * Each requirement with where to fix it. One the provider cannot check has
 * no status to show, so it is only its link.
 */
export function RequirementList({ requirements }: { requirements: AgentPaymentRequirement[] }) {
  const { t } = useTranslation()
  if (requirements.length === 0) return null

  return (
    <ul className="flex flex-col gap-2 text-base">
      {requirements.map((requirement) => {
        const { code, status, url } = requirement
        const text = requirementText(requirement)
        return (
          <li key={code} className="flex items-start gap-2" data-requirement={code}>
            {status !== 'unknown' && (
              <StepIcon status={status === 'met' ? 'done' : 'todo'} className="mt-0.5" />
            )}
            <span>
              {url ? <ExternalLink href={url}>{text}</ExternalLink> : text}
              {(status === 'met' || status === 'unmet') && (
                <span className="sr-only">
                  {' '}
                  ({t(`${KEY}.status.${status === 'met' ? 'done' : 'needs_action'}`)})
                </span>
              )}
            </span>
            {status === 'optional' && (
              <Badge variant="secondary">{t(`${KEY}.status.optional`)}</Badge>
            )}
          </li>
        )
      })}
    </ul>
  )
}
