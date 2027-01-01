import type { AgenticShoppingStatus, AgentPaymentRequirement } from '@spree/admin-sdk'
import { Badge, Button, StatusBadge, StepIcon } from '@spree/dashboard-ui'
import { ExternalLinkIcon, InfoIcon } from '@spree/dashboard-ui/icons'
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
 * A provider's checklist: what is met is quiet, and what is left has a button
 * to where it is done. One the provider cannot check shows no state of its own.
 */
export function RequirementList({ requirements }: { requirements: AgentPaymentRequirement[] }) {
  const { t } = useTranslation()

  return (
    <ul className="flex flex-col divide-y divide-border-subtle text-base">
      {requirements.map((requirement) => {
        const { code, status, url } = requirement
        const text = requirementText(requirement)
        const met = status === 'met'
        return (
          <li
            key={code}
            className="flex items-start gap-3 py-3 first:pt-0 last:pb-0"
            data-requirement={code}
          >
            {status === 'unknown' ? (
              <InfoIcon aria-hidden className="mt-0.5 size-4 shrink-0 text-muted-foreground" />
            ) : (
              <StepIcon status={met ? 'done' : 'todo'} className="mt-0.5" />
            )}
            <div className="flex min-w-0 flex-1 flex-col items-start gap-1.5">
              <span className={met ? 'text-muted-foreground' : undefined}>
                {text}
                {(met || status === 'unmet') && (
                  <span className="sr-only">
                    {' '}
                    ({t(`${KEY}.status.${met ? 'done' : 'needs_action'}`)})
                  </span>
                )}
              </span>
              {status === 'optional' && (
                <Badge variant="secondary">{t(`${KEY}.status.optional`)}</Badge>
              )}
            </div>
            {url && !met && (
              <Button asChild size="sm" variant="outline">
                <a
                  href={url}
                  target="_blank"
                  rel="noopener noreferrer"
                  aria-label={`${t(`${KEY}.steps.payment.open`)}: ${text}`}
                >
                  {t(`${KEY}.steps.payment.open`)}
                  <ExternalLinkIcon aria-hidden className="size-4" />
                </a>
              </Button>
            )}
          </li>
        )
      })}
    </ul>
  )
}
