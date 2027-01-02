import type { ApiKey } from '@spree/admin-sdk'
import {
  Alert,
  AlertDescription,
  Button,
  Dialog,
  DialogBody,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  useCopyToClipboard,
} from '@spree/dashboard-ui'
import { AlertTriangleIcon, CheckIcon, CopyIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'

/** One-shot reveal of a freshly created secret token. */
export function TokenRevealDialog({
  apiKey,
  onOpenChange,
}: {
  apiKey: ApiKey | null
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { copied, copy } = useCopyToClipboard()

  return (
    <Dialog open={!!apiKey} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.pages.settings.api_keys.save_secret_title')}</DialogTitle>
          <DialogDescription>
            {t('admin.pages.settings.api_keys.save_secret_description')}
          </DialogDescription>
        </DialogHeader>
        <DialogBody className="flex flex-col gap-3">
          <Alert variant="warning">
            <AlertTriangleIcon />
            <AlertDescription>{t('admin.api_keys.warning_treat_like_password')}</AlertDescription>
          </Alert>
          {apiKey?.plaintext_token && (
            <div className="flex items-center gap-2 rounded-xl border border-border-card bg-muted/40 px-4 py-3">
              <code className="flex-1 truncate font-mono text-base">{apiKey.plaintext_token}</code>
              <Button
                size="sm"
                variant="outline"
                onClick={() => copy(apiKey.plaintext_token ?? '')}
              >
                {copied ? <CheckIcon /> : <CopyIcon />}
                {copied ? t('admin.actions.copied') : t('admin.actions.copy')}
              </Button>
            </div>
          )}
        </DialogBody>
        <DialogFooter>
          <Button onClick={() => onOpenChange(false)}>{t('admin.actions.done')}</Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}
