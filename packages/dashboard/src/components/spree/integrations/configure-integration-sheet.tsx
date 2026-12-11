import type { Integration, IntegrationTypeDefinition } from '@spree/admin-sdk'
import { Can, defaultPreferences, PreferencesForm, Subject } from '@spree/dashboard-core'
import {
  Button,
  Item,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  Switch,
  useConfirm,
} from '@spree/dashboard-ui'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  useCreateIntegration,
  useDeleteIntegration,
  useTestIntegration,
  useUpdateIntegration,
} from '../../../hooks/use-integrations'
import { IntegrationLogs } from './integration-logs'
import { SetupGuideLink } from './setup-guide-link'

/**
 * Connect/configure sheet for one integration type. Shared between the
 * integrations gallery and inline-connect flows (a delivery method picking a
 * carrier rate provider can connect its integration without leaving the
 * form).
 */
export function ConfigureIntegrationSheet({
  type,
  integration,
  defaultActive = false,
  open,
  onOpenChange,
  onSaved,
}: {
  type: IntegrationTypeDefinition
  integration?: Integration
  /** Starting value of the Active switch when connecting a new integration. */
  defaultActive?: boolean
  open: boolean
  onOpenChange: (open: boolean) => void
  /** Called once a save succeeds, before the sheet closes; Cancel never calls it. */
  onSaved?: () => void
}) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const createMutation = useCreateIntegration()
  const updateMutation = useUpdateIntegration(integration?.id ?? '')
  const deleteMutation = useDeleteIntegration()
  const testMutation = useTestIntegration()

  // Seeded once per mount — the parent keys this sheet by type + record, so
  // switching integrations remounts with fresh state.
  const [preferences, setPreferences] = useState<Record<string, unknown>>(() =>
    integration
      ? ((integration.preferences as Record<string, unknown>) ?? {})
      : defaultPreferences(type.schema),
  )
  const [active, setActive] = useState(integration?.active ?? defaultActive)
  const [submitError, setSubmitError] = useState<string | null>(null)

  const saving = createMutation.isPending || updateMutation.isPending
  // Nothing may close the sheet or start another write while one is in flight.
  const busy = saving || deleteMutation.isPending

  async function handleSave() {
    setSubmitError(null)
    try {
      if (integration) {
        await updateMutation.mutateAsync({ active, preferences })
      } else {
        await createMutation.mutateAsync({ type: type.type, active, preferences })
      }
      onSaved?.()
      onOpenChange(false)
    } catch (err) {
      // A failed connection check, on activation or on changed credentials,
      // comes back as a 422 with the seller's message — surface it inline,
      // where the admin can act on it.
      setSubmitError(err instanceof Error ? err.message : String(err))
    }
  }

  async function handleDisconnect() {
    if (!integration) return
    const ok = await confirm({
      title: t('admin.integrations.disconnect_confirm.title'),
      message: t('admin.integrations.disconnect_confirm.message', { name: type.name }),
      variant: 'destructive',
      confirmLabel: t('admin.integrations.disconnect'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(integration.id).catch(() => undefined)
    onOpenChange(false)
  }

  return (
    <Sheet
      open={open}
      // Like the disabled Cancel, closing mid-save or mid-disconnect would let
      // a late result land after the merchant has moved on, even on another
      // integration's sheet.
      onOpenChange={(next) => {
        if (!next && busy) return
        onOpenChange(next)
      }}
    >
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{type.name}</SheetTitle>
          <SheetDescription>
            {integration
              ? t('admin.integrations.edit_description')
              : t('admin.integrations.connect_description')}
          </SheetDescription>
          <SetupGuideLink url={type.docs_url} />
        </SheetHeader>
        <div className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            {submitError && (
              <p className="text-destructive text-base" role="alert">
                {submitError}
              </p>
            )}

            <PreferencesForm schema={type.schema} values={preferences} onChange={setPreferences} />

            <div className="flex items-center justify-between gap-3">
              <div className="flex flex-col">
                <span className="font-medium text-base">
                  {t('admin.integrations.active_toggle.label')}
                </span>
                <span className="text-muted-foreground text-xs">
                  {t('admin.integrations.active_toggle.help')}
                </span>
              </div>
              <Switch checked={active} onCheckedChange={setActive} />
            </div>

            {integration && (
              <TestConnectionRow
                onTest={() => testMutation.mutateAsync(integration.id)}
                testing={testMutation.isPending}
                result={testMutation.data}
              />
            )}

            {integration && type.call_log && <IntegrationLogs integrationId={integration.id} />}
          </div>
          <SheetFooter>
            {integration && (
              <Can I="destroy" a={Subject.Integration}>
                <Button
                  type="button"
                  variant="destructive"
                  onClick={handleDisconnect}
                  disabled={busy}
                  className="mr-auto"
                >
                  {t('admin.integrations.disconnect')}
                </Button>
              </Can>
            )}
            <Button
              type="button"
              variant="outline"
              onClick={() => onOpenChange(false)}
              disabled={busy}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Can I={integration ? 'update' : 'create'} a={Subject.Integration}>
              <Button type="button" onClick={handleSave} disabled={busy}>
                {saving
                  ? t('admin.actions.saving')
                  : integration
                    ? t('admin.actions.save')
                    : t('admin.integrations.connect_cta')}
              </Button>
            </Can>
          </SheetFooter>
        </div>
      </SheetContent>
    </Sheet>
  )
}

function TestConnectionRow({
  onTest,
  testing,
  result,
}: {
  onTest: () => Promise<unknown>
  testing: boolean
  result?: { connected: boolean; error_message: string | null }
}) {
  const { t } = useTranslation()

  return (
    <Item variant="outline" className="flex-col items-stretch gap-2">
      <div className="flex items-center justify-between gap-3">
        <span className="font-medium text-base">{t('admin.integrations.test.label')}</span>
        <Button
          type="button"
          variant="outline"
          size="sm"
          onClick={() => onTest().catch(() => undefined)}
          disabled={testing}
        >
          {testing ? t('admin.integrations.test.testing') : t('admin.integrations.test.run')}
        </Button>
      </div>
      {result &&
        (result.connected ? (
          <p className="text-base text-success">{t('admin.integrations.test.success')}</p>
        ) : (
          <p className="text-destructive text-base" role="alert">
            {result.error_message ?? t('admin.integrations.test.failure')}
          </p>
        ))}
    </Item>
  )
}
