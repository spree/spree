import type { DeliveryProfile } from '@spree/admin-sdk'
import { PageHeader, Slot, Subject, usePermissions } from '@spree/dashboard-core'
import {
  Badge,
  DropdownMenuItem,
  ErrorState,
  ResourceLayout,
  useConfirm,
} from '@spree/dashboard-ui'
import { StarIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import { DeliveryProfileGeneralCard } from '../../../../../../components/spree/shipping/delivery-profile-general-card'
import { DeliveryZonesAndMethodsSection } from '../../../../../../components/spree/shipping/delivery-zones-and-methods-section'
import {
  useDeleteDeliveryProfile,
  useDeliveryProfile,
  useUpdateDeliveryProfile,
} from '../../../../../../hooks/use-delivery-profiles'

/**
 * The method sheet is driven from the URL so a deep link opens it over a live
 * profile page: `method` is either a method's ID or `new`, and `zone`, `group`
 * and `provider` preselect what a new method is being created for.
 */
const profileDetailSearchSchema = z.object({
  method: z.string().optional(),
  zone: z.string().optional(),
  group: z.string().optional(),
  provider: z.enum(['pickup', 'digital']).optional(),
})

export const Route = createFileRoute(
  '/_authenticated/$storeId/settings/delivery-profiles/$profileId/',
)({
  validateSearch: profileDetailSearchSchema,
  component: DeliveryProfileDetailPage,
})

function DeliveryProfileDetailPage() {
  const { t } = useTranslation()
  const { profileId } = Route.useParams()
  const { data: profile, isLoading, error, refetch } = useDeliveryProfile(profileId)

  if (isLoading) {
    return <p className="text-muted-foreground">{t('admin.common.loading')}</p>
  }
  if (error || !profile) {
    return (
      <ErrorState
        title={t('admin.delivery_profiles.detail.load_failed_title')}
        description={error instanceof Error ? error.message : undefined}
        onRetry={() => refetch()}
      />
    )
  }
  return <DeliveryProfileDetailBody profile={profile} />
}

function DeliveryProfileDetailBody({ profile }: { profile: DeliveryProfile }) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const search = Route.useSearch()
  const navigate = useNavigate()
  const confirm = useConfirm()
  const { permissions } = usePermissions()
  const deleteMutation = useDeleteDeliveryProfile()
  const updateMutation = useUpdateDeliveryProfile(profile.id)

  // PageHeader owns the confirmation; this runs once the user has confirmed.
  async function handleDelete() {
    await deleteMutation.mutateAsync(profile.id)
    navigate({ to: '/$storeId/settings/delivery-profiles', params: { storeId } })
  }

  async function handleMakeDefault() {
    const ok = await confirm({
      title: t('admin.delivery_profiles.default_confirm.title'),
      message: t('admin.delivery_profiles.default_confirm.message', { name: profile.name }),
      confirmLabel: t('admin.delivery_profiles.make_default'),
    })
    if (!ok) return
    await updateMutation.mutateAsync({ default: true }).catch(() => undefined)
  }

  return (
    <ResourceLayout
      header={
        <PageHeader
          title={profile.name}
          backTo="settings/delivery-profiles"
          badges={
            <>
              <Badge variant="outline">
                {t(`admin.delivery_profiles.kinds.${profile.kind}`, { defaultValue: profile.kind })}
              </Badge>
              {profile.default && (
                <Badge variant="secondary">{t('admin.delivery_profiles.default_badge')}</Badge>
              )}
            </>
          }
          dropdownItems={
            !profile.default &&
            permissions.can('update', Subject.DeliveryProfile) && (
              <DropdownMenuItem onClick={handleMakeDefault} disabled={updateMutation.isPending}>
                <StarIcon className="size-4" />
                {t('admin.delivery_profiles.make_default')}
              </DropdownMenuItem>
            )
          }
          resource={profile}
          endpoint={`/api/v3/admin/delivery_profiles/${profile.id}`}
          onDelete={profile.default ? undefined : handleDelete}
          deleteLabel={t('admin.delivery_profiles.detail.delete_label')}
          deleteConfirmTitle={t('admin.delivery_profiles.delete_confirm.title')}
          deleteConfirmMessage={t('admin.delivery_profiles.delete_confirm.message', {
            name: profile.name,
          })}
        />
      }
      main={
        <>
          <DeliveryZonesAndMethodsSection profile={profile} search={search} />
          <Slot name="delivery_profile.form_main" context={{ deliveryProfile: profile }} />
        </>
      }
      sidebar={
        <>
          <DeliveryProfileGeneralCard profile={profile} />
          <Slot name="delivery_profile.form_sidebar" context={{ deliveryProfile: profile }} />
        </>
      }
    />
  )
}
