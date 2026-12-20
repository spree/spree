import { Tooltip, TooltipContent, TooltipTrigger } from '@spree/dashboard-ui'

// The user agent can be longer than the column, so the full value is in a tooltip.
export function AgentUserAgentCell({ value }: { value: string | null | undefined }) {
  if (!value) return '—'

  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <button type="button" className="block max-w-64 truncate rounded-sm text-left">
          {value}
        </button>
      </TooltipTrigger>
      <TooltipContent className="break-all">{value}</TooltipContent>
    </Tooltip>
  )
}
