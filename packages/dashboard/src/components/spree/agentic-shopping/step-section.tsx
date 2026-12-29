import type { AgenticShoppingStep } from '@spree/admin-sdk'
import { Section, SectionActions, SectionHeader, SectionTitle } from '@spree/dashboard-ui'
import {
  CreditCardIcon,
  MessageCircleIcon,
  SparklesIcon,
  StoreIcon,
} from '@spree/dashboard-ui/icons'
import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { GuideStatus } from './requirements'

const KEY = 'admin.pages.settings.agentic_shopping'

const ICONS = {
  storefront: StoreIcon,
  shopper_information: MessageCircleIcon,
  payment: CreditCardIcon,
  try_it: SparklesIcon,
}

/** One step of the guide: what it is for, how far it is, and its card. */
export function StepSection({
  step,
  children,
}: {
  step: AgenticShoppingStep
  children: ReactNode
}) {
  const { t } = useTranslation()
  const Icon = ICONS[step.key]

  return (
    <Section data-step={step.key}>
      <div>
        <SectionHeader>
          <SectionTitle>
            <Icon />
            {t(`${KEY}.steps.${step.key}.title`)}
          </SectionTitle>
          {/* Trying the store out is never finished, so it has no status. */}
          {step.key !== 'try_it' && (
            <SectionActions role="status">
              <GuideStatus status={step.status} />
            </SectionActions>
          )}
        </SectionHeader>
        <p className="text-base text-muted-foreground">
          {t(`${KEY}.steps.${step.key}.description`)}
        </p>
      </div>
      {children}
    </Section>
  )
}
