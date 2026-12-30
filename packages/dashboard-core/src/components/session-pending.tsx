import { ErrorState } from '@spree/dashboard-ui'
import { Loader2Icon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import { useAuth } from '../hooks/use-auth'

/**
 * Shown while the session is being checked on load, and when it could not be:
 * a check refused for too many requests says why and offers another try,
 * rather than leaving the page blank or asking for a sign-in.
 */
export function SessionPending() {
  const { t } = useTranslation()
  const { restoreError } = useAuth()

  return (
    <div className="flex min-h-svh items-center justify-center p-6">
      {restoreError ? (
        <ErrorState error={restoreError} onRetry={() => window.location.reload()} />
      ) : (
        // Fades in late: the check usually ends before anyone needs to see it.
        <output
          aria-label={t('admin.common.loading')}
          className="fade-in animate-in fill-mode-both delay-500 duration-300"
        >
          <Loader2Icon className="size-5 animate-spin text-muted-foreground" />
        </output>
      )}
    </div>
  )
}
