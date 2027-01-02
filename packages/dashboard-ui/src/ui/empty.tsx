import { cva, type VariantProps } from 'class-variance-authority'

import { cn } from '../lib/utils'
import { Skeleton } from './skeleton'

function Empty({ className, ...props }: React.ComponentProps<'div'>) {
  return (
    <div
      data-slot="empty"
      className={cn(
        'flex w-full min-w-0 flex-1 flex-col items-center justify-center gap-4 rounded-xl border-dashed p-6 text-center text-balance',
        className,
      )}
      {...props}
    />
  )
}

function EmptyHeader({ className, ...props }: React.ComponentProps<'div'>) {
  return (
    <div
      data-slot="empty-header"
      className={cn('flex max-w-sm flex-col items-center gap-2', className)}
      {...props}
    />
  )
}

const emptyMediaVariants = cva(
  'mb-2 flex shrink-0 items-center justify-center [&_svg]:pointer-events-none [&_svg]:shrink-0',
  {
    variants: {
      variant: {
        default: 'bg-transparent',
        // The tile decides the icon's size and colour, over whatever classes the
        // icon came with: a plugin's table may still pass a large grey one.
        icon: 'icon-tile size-11 rounded-xl [&_svg]:size-5! [&_svg]:text-inherit!',
      },
    },
    defaultVariants: {
      variant: 'default',
    },
  },
)

function EmptyMedia({
  className,
  variant = 'default',
  ...props
}: React.ComponentProps<'div'> & VariantProps<typeof emptyMediaVariants>) {
  return (
    <div
      data-slot="empty-icon"
      data-variant={variant}
      className={cn(emptyMediaVariants({ variant, className }))}
      {...props}
    />
  )
}

function EmptyTitle({ className, ...props }: React.ComponentProps<'div'>) {
  return (
    <div
      data-slot="empty-title"
      className={cn(
        'cn-font-heading text-base font-semibold tracking-tight text-foreground',
        className,
      )}
      {...props}
    />
  )
}

function EmptyDescription({ className, ...props }: React.ComponentProps<'p'>) {
  return (
    <div
      data-slot="empty-description"
      className={cn(
        'text-base/relaxed text-muted-foreground [&>a]:underline [&>a]:underline-offset-4 [&>a:hover]:text-primary',
        className,
      )}
      {...props}
    />
  )
}

function EmptyContent({ className, ...props }: React.ComponentProps<'div'>) {
  return (
    <div
      data-slot="empty-content"
      className={cn(
        'flex w-full max-w-sm min-w-0 flex-col items-center gap-2.5 text-base text-balance',
        className,
      )}
      {...props}
    />
  )
}

/**
 * Stands in for an icon-and-title `Empty` while its data loads, at the same
 * size, so the section doesn't grow when the empty state replaces it.
 */
function EmptySkeleton({ label, className }: { label: string; className?: string }) {
  return (
    <Empty role="status" aria-label={label} className={className}>
      <EmptyHeader>
        <Skeleton className="mb-2 size-11 rounded-xl" />
        <Skeleton className="h-5 w-32" />
      </EmptyHeader>
    </Empty>
  )
}

export { Empty, EmptyContent, EmptyDescription, EmptyHeader, EmptyMedia, EmptySkeleton, EmptyTitle }
