import { Tooltip, TooltipContent, TooltipTrigger } from '../ui/tooltip'

/** Muted text cut to one line, with more of it in a tooltip. For table cells. */
export function TruncatedText({ children }: { children: string }) {
  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <button type="button" className="cursor-default rounded-sm text-left">
          <span className="line-clamp-1 text-muted-foreground">{children}</span>
        </button>
      </TooltipTrigger>
      <TooltipContent>
        <span className="line-clamp-6">{children}</span>
      </TooltipContent>
    </Tooltip>
  )
}
