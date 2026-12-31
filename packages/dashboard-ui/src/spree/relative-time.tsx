import { format, formatDistanceToNow } from 'date-fns'
import { formatInTimeZone } from 'date-fns-tz'
import type { ComponentProps, ReactNode } from 'react'
import { activeDateLocale } from '../lib/date-locale'
import { cn } from '../lib/utils'
import { Tooltip, TooltipContent, TooltipTrigger } from '../ui/tooltip'

type TooltipContentProps = ComponentProps<typeof TooltipContent>

type RelativeTimeProps = {
  iso: string | null | undefined
  fallback?: ReactNode
  prefix?: ReactNode
  className?: string
  /** IANA time zone of the date in the tooltip. Defaults to the browser's. */
  timezone?: string
  side?: TooltipContentProps['side']
  align?: TooltipContentProps['align']
}

export function RelativeTime({
  iso,
  fallback = '—',
  prefix,
  className,
  timezone,
  side,
  align,
}: RelativeTimeProps) {
  if (!iso) return <>{fallback}</>

  const date = new Date(iso)
  if (Number.isNaN(date.getTime())) return <>{fallback}</>

  const locale = activeDateLocale()
  const relative = formatDistanceToNow(date, { addSuffix: true, locale })
  const absolute = timezone
    ? formatInTimeZone(date, timezone, 'PPpp', { locale })
    : format(date, 'PPpp', { locale })

  return (
    <Tooltip>
      <TooltipTrigger asChild>
        {/* Focusable, so the exact date opens on focus as well as hover. */}
        <button type="button" className={cn('cursor-default rounded-sm', className)}>
          <time dateTime={iso}>
            {prefix}
            {prefix ? ' ' : null}
            {relative}
          </time>
        </button>
      </TooltipTrigger>
      <TooltipContent side={side} align={align}>
        {absolute}
      </TooltipContent>
    </Tooltip>
  )
}
