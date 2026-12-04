import { useStore } from '@spree/dashboard-core'
import { Link } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { useStoreSettings } from '../../hooks/use-store-settings'

/**
 * Whether the store's default business entity cannot issue an invoice yet:
 * none added, or one missing its address or tax number. Read off the
 * Getting Started task, so the two always agree.
 */
export function useBusinessEntityIncomplete() {
  const { data: store } = useStoreSettings()
  const task = store?.setup_tasks.find((setupTask) => setupTask.name === 'setup_business_entity')
  return Boolean(task && !task.done)
}

/** What invoicing still needs, with a link to where it is entered. */
export function BusinessEntityNotice() {
  const { t } = useTranslation()
  const { storeId } = useStore()

  return (
    <span>
      {t('admin.business_entity_notice.text')}{' '}
      <Link
        to="/$storeId/settings/business-entities"
        params={{ storeId }}
        className="font-medium underline underline-offset-4"
      >
        {t('admin.business_entity_notice.link')}
      </Link>
    </span>
  )
}
