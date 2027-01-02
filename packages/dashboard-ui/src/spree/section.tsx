import type * as React from 'react'
import { cn } from '../lib/utils'
import { type Tint, tintClasses } from './icon-tile'

/**
 * A titled group of cards on a page — an order's fulfillments, its returns.
 * The heading sits on the page with no frame of its own, and each record
 * below it is a card: a card inside a card would box the records twice.
 */
function Section({ className, ...props }: React.ComponentProps<'section'>) {
  return (
    <section
      data-slot="section"
      className={cn('flex min-w-0 flex-col gap-3', className)}
      {...props}
    />
  )
}

/** The heading row: a `SectionTitle`, then `SectionActions` at the end. */
function SectionHeader({ className, ...props }: React.ComponentProps<'div'>) {
  return (
    <div
      data-slot="section-header"
      className={cn('flex min-h-8 flex-wrap items-center gap-2', className)}
      {...props}
    />
  )
}

/**
 * A leading icon is set in a tinted tile, so the heading reads as one without
 * a frame. `tint` names the kind of thing listed: green for money, orange for
 * stock and delivery, violet for what happens after a sale, pink for discounts
 * and gifts, teal for people and places, blue for the rest.
 */
function SectionTitle({
  className,
  tint = 'blue',
  ...props
}: React.ComponentProps<'h2'> & { tint?: Tint }) {
  return (
    <h2
      data-slot="section-title"
      className={cn(
        'flex min-w-0 flex-auto items-center gap-2.5 font-semibold text-base',
        tintClasses[tint],
        '[&>svg:first-child]:box-content [&>svg:first-child]:size-4 [&>svg:first-child]:rounded-lg [&>svg:first-child]:p-[7px] [&>svg:first-child]:icon-tile',
        className,
      )}
      {...props}
    />
  )
}

function SectionActions({ className, ...props }: React.ComponentProps<'div'>) {
  return (
    <div
      data-slot="section-actions"
      className={cn('flex shrink-0 items-center gap-2', className)}
      {...props}
    />
  )
}

export { Section, SectionActions, SectionHeader, SectionTitle }
