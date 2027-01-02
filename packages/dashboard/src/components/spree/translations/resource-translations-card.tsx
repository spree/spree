import {
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CollapsibleCard,
} from '@spree/dashboard-ui'
import { LanguagesIcon } from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  type TranslatableResourceType,
  useResourceTranslations,
} from '../../../hooks/use-translations'
import { NoLocalesEmpty } from './no-locales-empty'
import { ResourceTranslationsDialog } from './resource-translations-dialog'

interface ResourceTranslationsCardProps {
  /** Public resource token, e.g. `product`, `category`, `option_type`. */
  resourceType: TranslatableResourceType
  /** Prefixed id of the resource being translated. */
  resourceId: string
  /**
   * Limits the record's own rows, and the coverage summary, to these field
   * keys. Records translated with it (its text custom fields) are always listed.
   */
  fields?: readonly string[]
  /** Start folded, on a page where translating is one of many things to do. */
  collapsible?: boolean
}

/**
 * Launcher card for the full-page translations editor — works for any
 * translatable resource. Shows how many target locales the resource is
 * translated into and opens the editor dialog. Both the card and the dialog are
 * resource-agnostic: pass a `resourceType` token and an id, no per-resource
 * adapter needed.
 */
export function ResourceTranslationsCard({
  resourceType,
  resourceId,
  fields,
  collapsible = false,
}: ResourceTranslationsCardProps) {
  const { t } = useTranslation()
  const [open, setOpen] = useState(false)
  const { data } = useResourceTranslations(resourceType, resourceId)

  const targetLocales = data ? data.supported_locales.filter((l) => l !== data.default_locale) : []
  const translatedCount = targetLocales.filter((l) => {
    const translated = data?.translations[l]
    if (!fields) return (translated?.translated_field_count ?? 0) > 0
    return fields.some((field) => !!translated?.[field])
  }).length

  const icon = <LanguagesIcon className="size-4" />
  const manage = targetLocales.length > 0 && (
    <Button type="button" size="sm" variant="outline" onClick={() => setOpen(true)}>
      <LanguagesIcon />
      {t('admin.translations.manage')}
    </Button>
  )
  const body =
    targetLocales.length === 0 ? (
      <NoLocalesEmpty className="py-4" />
    ) : (
      <p className="text-base text-muted-foreground">
        {t('admin.translations.coverage_summary', {
          translated: translatedCount,
          total: targetLocales.length,
        })}
      </p>
    )

  return (
    <>
      {collapsible ? (
        <CollapsibleCard
          title={t('admin.translations.title')}
          icon={icon}
          count={translatedCount}
          actions={manage}
        >
          {body}
        </CollapsibleCard>
      ) : (
        <Card>
          <CardHeader className="flex flex-row items-center justify-between gap-3 space-y-0">
            <CardTitle>
              {icon}
              {t('admin.translations.title')}
            </CardTitle>
            {manage}
          </CardHeader>
          <CardContent>{body}</CardContent>
        </Card>
      )}
      <ResourceTranslationsDialog
        open={open}
        onOpenChange={setOpen}
        resourceType={resourceType}
        resourceId={resourceId}
        fields={fields}
      />
    </>
  )
}
