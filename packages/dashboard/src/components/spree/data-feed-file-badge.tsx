import { StatusBadge, Tooltip, TooltipContent, TooltipTrigger } from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'
import { DATA_FEED_FILE_STATUS, type DataFeedFileState } from '../../lib/data-feed-files'

/** A feed file's state; a failed one explains itself on hover and focus. */
export function DataFeedFileBadge({ state }: { state: DataFeedFileState }) {
  const { t } = useTranslation()
  const badge = (
    <StatusBadge
      status={DATA_FEED_FILE_STATUS[state]}
      label={t(`admin.data_feeds.states.${state}`)}
    />
  )
  if (state !== 'generation_failed' && state !== 'storefront_url_missing') return badge

  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <button type="button" className="cursor-help rounded-sm">
          {badge}
        </button>
      </TooltipTrigger>
      <TooltipContent>{t(`admin.data_feeds.state_help.${state}`)}</TooltipContent>
    </Tooltip>
  )
}
