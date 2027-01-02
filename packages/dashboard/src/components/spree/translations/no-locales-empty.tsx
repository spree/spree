import { useStore } from '@spree/dashboard-core'
import {
  Button,
  Empty,
  EmptyContent,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
} from '@spree/dashboard-ui'
import { LanguagesIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'

/** Shown where there is nothing to translate into: markets decide a store's languages. */
export function NoLocalesEmpty({ className }: { className?: string }) {
  const { t } = useTranslation()
  const { storeId } = useStore()

  return (
    <Empty className={className}>
      <EmptyHeader>
        <EmptyMedia variant="icon">
          <LanguagesIcon />
        </EmptyMedia>
        <EmptyTitle>{t('admin.pages.translations.no_locales_title')}</EmptyTitle>
        <EmptyDescription>{t('admin.pages.translations.no_locales_description')}</EmptyDescription>
      </EmptyHeader>
      <EmptyContent>
        <Button variant="outline" size="sm" asChild>
          <Link to="/$storeId/settings/markets" params={{ storeId }}>
            {t('admin.taxes.manage_markets')}
          </Link>
        </Button>
      </EmptyContent>
    </Empty>
  )
}
