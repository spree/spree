import type { Order } from '@spree/admin-sdk'
import {
  Badge,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from '@spree/dashboard-ui'
import { BotIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'

/**
 * The shopping agent that started this order, and whether the call that
 * created its cart was signed and verified. Renders nothing for an order no
 * agent started.
 */
export function OrderAgentCard({ order }: { order: Order }) {
  const { t } = useTranslation()

  if (!order.agent_name && !order.agent_user_agent) return null

  const verification = order.agent_verified ? 'verified' : 'unverified'

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.orders.detail.agent.title')}</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-2 text-base">
        <div className="flex items-center gap-2">
          <BotIcon className="size-4 shrink-0 text-muted-foreground" />
          <Tooltip>
            <TooltipTrigger asChild>
              <button type="button" className="min-w-0 truncate rounded-sm text-left">
                {order.agent_name ?? order.agent_user_agent}
              </button>
            </TooltipTrigger>
            <TooltipContent>{order.agent_user_agent ?? order.agent_name}</TooltipContent>
          </Tooltip>
          <Tooltip>
            <TooltipTrigger asChild>
              <button type="button" className="cursor-help rounded-sm">
                <Badge variant={order.agent_verified ? 'secondary' : 'outline'}>
                  {t(`admin.orders.detail.agent.${verification}`)}
                </Badge>
              </button>
            </TooltipTrigger>
            <TooltipContent>{t(`admin.orders.detail.agent.${verification}_help`)}</TooltipContent>
          </Tooltip>
        </div>
        {/* The name is only the address's host, which may hold many people's files. */}
        {order.agent_profile_url && (
          <span className="text-xs break-all text-muted-foreground">{order.agent_profile_url}</span>
        )}
        {order.agent_handed_off_at && (
          <span className="text-xs text-muted-foreground">
            {t('admin.orders.detail.agent.handed_off')}
          </span>
        )}
      </CardContent>
    </Card>
  )
}
