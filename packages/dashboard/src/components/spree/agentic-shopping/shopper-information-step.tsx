import type { AgenticShoppingStep } from '@spree/admin-sdk'
import { Subject, usePermissions, useStore } from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardFooter,
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
  Skeleton,
  StepIcon,
} from '@spree/dashboard-ui'
import { Link } from '@tanstack/react-router'
import { type ReactNode, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useDeliveryProfiles } from '../../../hooks/use-delivery-profiles'
import { usePolicies } from '../../../hooks/use-policies'
import { policyHintKey } from '../policy-hint'
import { CreatePolicySheet, EditPolicySheet } from '../policy-sheets'

const KEY = 'admin.pages.settings.agentic_shopping.steps.shopper_information'

/** What assistants answer from: each policy, written here, and the delivery methods. */
export function ShopperInformationStep({ step }: { step: AgenticShoppingStep }) {
  const { t } = useTranslation()
  const { storeId } = useStore()
  const { permissions } = usePermissions()
  const canReadPolicies = permissions.can('read', Subject.Policy)
  const policies = usePolicies({ enabled: canReadPolicies })
  const [editing, setEditing] = useState<string | null>(null)
  const [creating, setCreating] = useState(false)
  const canWrite = permissions.can('update', Subject.Policy)

  return (
    <Card>
      <ul className="divide-y divide-border-subtle">
        {policies.isLoading && (
          <li className="px-3.5 py-3">
            <Skeleton className="h-10 w-full" />
          </li>
        )}
        {policies.data?.data.map((policy) => {
          const written = !!policy.body
          return (
            <InformationRow
              key={policy.id}
              name={policy.name}
              done={written}
              description={t(written ? `${KEY}.policy_written` : policyHintKey(policy.slug))}
            >
              {canWrite && (
                <Button
                  size="sm"
                  variant="outline"
                  aria-label={`${t(written ? 'admin.actions.edit' : `${KEY}.write`)}: ${policy.name}`}
                  onClick={() => setEditing(policy.id)}
                >
                  {t(written ? 'admin.actions.edit' : `${KEY}.write`)}
                </Button>
              )}
            </InformationRow>
          )
        })}
        {policies.data?.data.length === 0 && (
          <InformationRow
            name={t(`${KEY}.policies`)}
            done={false}
            description={t('admin.policies.hints.other')}
          >
            {permissions.can('create', Subject.Policy) && (
              <Button size="sm" variant="outline" onClick={() => setCreating(true)}>
                {t('admin.policies.add_cta')}
              </Button>
            )}
          </InformationRow>
        )}
        <DeliveryRow
          missing={step.requirements.some(({ code }) => code === 'delivery_methods_missing')}
        />
      </ul>
      {canReadPolicies && (
        <CardFooter className="mx-3.5 justify-end py-3">
          <Button asChild size="sm" variant="ghost">
            <Link to="/$storeId/settings/policies" params={{ storeId }}>
              {t(`${KEY}.manage_policies`)}
            </Link>
          </Button>
        </CardFooter>
      )}
      {editing && (
        <EditPolicySheet
          key={editing}
          id={editing}
          open
          onOpenChange={(open) => !open && setEditing(null)}
        />
      )}
      {creating && <CreatePolicySheet open onOpenChange={setCreating} />}
    </Card>
  )
}

/** Leads to the profile a first delivery method belongs in, or to all of them. */
function DeliveryRow({ missing }: { missing: boolean }) {
  const { t } = useTranslation()
  const { storeId } = useStore()
  const { data: profiles } = useDeliveryProfiles()
  const profile = missing ? profiles?.data.find((candidate) => candidate.default) : undefined
  const label = t(missing ? `${KEY}.add_delivery_method` : 'admin.actions.edit')

  return (
    <InformationRow
      name={t(`${KEY}.delivery_methods`)}
      done={!missing}
      description={t(`${KEY}.${missing ? 'delivery_methods_hint' : 'delivery_methods_done'}`)}
    >
      <Button asChild size="sm" variant="outline">
        {profile ? (
          <Link
            to="/$storeId/settings/delivery-profiles/$profileId"
            params={{ storeId, profileId: profile.id }}
          >
            {label}
          </Link>
        ) : (
          <Link
            to="/$storeId/settings/delivery-profiles"
            params={{ storeId }}
            aria-label={`${label}: ${t(`${KEY}.delivery_methods`)}`}
          >
            {label}
          </Link>
        )}
      </Button>
    </InformationRow>
  )
}

function InformationRow({
  name,
  done,
  description,
  children,
}: {
  name: string
  done: boolean
  description: string
  children: ReactNode
}) {
  const { t } = useTranslation()
  const status = `admin.pages.settings.agentic_shopping.status.${done ? 'done' : 'optional'}`

  return (
    <li data-information={name}>
      <Item className="flex-nowrap gap-3 rounded-none border-0 px-3.5 py-3">
        <ItemMedia>
          <StepIcon status={done ? 'done' : 'todo'} className="size-5" />
        </ItemMedia>
        <ItemContent className="min-w-0">
          <ItemTitle>
            {name}
            <span className="sr-only">({t(status)})</span>
          </ItemTitle>
          <ItemDescription className="line-clamp-none">{description}</ItemDescription>
        </ItemContent>
        <ItemActions className="shrink-0">{children}</ItemActions>
      </Item>
    </li>
  )
}
