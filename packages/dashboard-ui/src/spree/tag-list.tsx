import { Badge } from '../ui/badge'
import { Tooltip, TooltipContent, TooltipTrigger } from '../ui/tooltip'

interface TagListProps {
  tags: string[] | null | undefined
  /** Rendered when there are no tags. Defaults to em-dash to match other empty cells. */
  empty?: string
  /** Tags shown before the rest collapse into a "+N" badge. */
  max?: number
}

/**
 * Renders a list of tag names as small secondary badges, wrapping when the
 * column is narrow. Used as the default cell renderer for the `tags` column
 * on resource tables that expose taggable resources (products, customers,
 * orders). Past `max` tags the rest collapse into a "+N" badge whose tooltip
 * lists them, so one heavily tagged record doesn't turn its row into a wall.
 */
export function TagList({ tags, empty = '—', max = 3 }: TagListProps) {
  if (!tags || tags.length === 0) return <>{empty}</>
  const hidden = tags.slice(max)
  return (
    <div className="flex flex-wrap gap-1">
      {tags.slice(0, max).map((tag) => (
        <Badge key={tag} variant="secondary">
          {tag}
        </Badge>
      ))}
      {hidden.length > 0 && (
        <Tooltip>
          <TooltipTrigger asChild>
            <button
              type="button"
              className="rounded-full outline-none focus-visible:shadow-field-focus"
            >
              <Badge variant="secondary" className="tabular-nums">
                +{hidden.length}
              </Badge>
            </button>
          </TooltipTrigger>
          <TooltipContent className="max-w-xs">{hidden.join(', ')}</TooltipContent>
        </Tooltip>
      )}
    </div>
  )
}
