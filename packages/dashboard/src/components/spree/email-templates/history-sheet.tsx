import type { EmailTemplateRevision } from '@spree/admin-sdk'
import { ActorLabel } from '@spree/dashboard-core'
import {
  Button,
  Item,
  RelativeTime,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetHeader,
  SheetTitle,
  Skeleton,
} from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'

/** Published versions of a template, newest first, each one restorable into the draft. */
export function EmailTemplateHistorySheet({
  open,
  onOpenChange,
  revisions,
  isLoading,
  canRestore,
  restoring,
  onRestore,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
  revisions?: EmailTemplateRevision[]
  isLoading: boolean
  canRestore: boolean
  restoring: boolean
  onRestore: (revision: EmailTemplateRevision) => void
}) {
  const { t } = useTranslation()

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent className="sm:max-w-lg">
        <SheetHeader>
          <SheetTitle>{t('admin.email_templates.history.title')}</SheetTitle>
          <SheetDescription>{t('admin.email_templates.history.description')}</SheetDescription>
        </SheetHeader>
        <div className="flex flex-col gap-3 overflow-y-auto px-5 pb-4">
          {isLoading && <Skeleton className="h-24 w-full" />}
          {!isLoading && !revisions?.length && (
            <p className="text-base text-muted-foreground">
              {t('admin.email_templates.history.empty')}
            </p>
          )}
          {revisions?.map((revision, index) => (
            <Item variant="outline" key={revision.id} className="flex-col items-stretch gap-2">
              <div className="flex items-center justify-between gap-2 text-base">
                <div className="flex flex-col">
                  <span className="font-medium">
                    {index === 0
                      ? t('admin.email_templates.history.latest')
                      : t('admin.email_templates.history.version', {
                          number: revisions.length - index,
                        })}
                  </span>
                  <span className="text-muted-foreground">
                    <RelativeTime iso={revision.created_at} />
                    {revision.published_by && (
                      <>
                        {' · '}
                        <ActorLabel actor={revision.published_by} />
                      </>
                    )}
                  </span>
                </div>
                {canRestore && (
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={restoring}
                    onClick={() => onRestore(revision)}
                  >
                    {t('admin.email_templates.history.restore')}
                  </Button>
                )}
              </div>
              {revision.subject && <p className="truncate text-base">{revision.subject}</p>}
              <pre className="max-h-40 overflow-auto rounded-xl bg-muted p-3 font-mono text-xs">
                {revision.body}
              </pre>
            </Item>
          ))}
        </div>
      </SheetContent>
    </Sheet>
  )
}
