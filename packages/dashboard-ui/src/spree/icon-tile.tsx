import type * as React from 'react'
import { cn } from '../lib/utils'

/**
 * A decorative hue that tells one kind of thing from another. Never a state:
 * those are `StatusBadge` tones.
 */
export type Tint = 'blue' | 'violet' | 'pink' | 'orange' | 'green' | 'teal'

/** Recolours every `icon-tile` inside the element that carries it. */
export const tintClasses: Record<Tint, string> = {
  blue: 'tint-blue',
  violet: 'tint-violet',
  pink: 'tint-pink',
  orange: 'tint-orange',
  green: 'tint-green',
  teal: 'tint-teal',
}

const TINTS = Object.keys(tintClasses) as Tint[]

/** The same tint for the same text every time, for a person's initials. */
export function tintFor(seed: string): Tint {
  let hash = 0
  for (const char of seed) hash = (hash * 31 + (char.codePointAt(0) ?? 0)) >>> 0
  return TINTS[hash % TINTS.length]
}

/** An icon in a small tinted tile. */
export function IconTile({
  tint = 'blue',
  className,
  ...props
}: React.ComponentProps<'span'> & { tint?: Tint }) {
  return (
    <span
      data-slot="icon-tile"
      className={cn(
        "icon-tile size-8 rounded-lg [&_svg:not([class*='size-'])]:size-4",
        tintClasses[tint],
        className,
      )}
      {...props}
    />
  )
}
