import { cva, type VariantProps } from 'class-variance-authority'
import type * as React from 'react'
import { cn } from '../lib/utils'
import { Slot } from './slot'

const buttonVariants = cva(
  "group/button inline-flex shrink-0 items-center justify-center gap-2 rounded-full border border-transparent text-base font-medium whitespace-nowrap cursor-pointer select-none no-underline transition-[color,background-color,border-color,box-shadow,transform,translate,scale] duration-100 ease-out outline-none active:scale-[0.98] motion-reduce:active:scale-100 focus-visible:border-blue-500 focus-visible:shadow-[0_0_0_3px_color-mix(in_srgb,var(--ring)_15%,transparent)] disabled:pointer-events-none disabled:opacity-70 disabled:cursor-not-allowed aria-invalid:border-destructive [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg:not([class*='size-'])]:size-4",
  {
    variants: {
      variant: {
        // Buttons with chrome (primary, outline, destructive) take the field's
        // `shadow-control`, so a button and the field beside it share one lift.
        // Disabled drops the fill rather than fading it: a faded black (or, in
        // dark mode, white) pill still reads as the page's live primary action.
        default:
          'bg-primary bg-linear-to-b from-white/12 to-transparent text-primary-foreground shadow-control hover:bg-primary/85 disabled:border-border disabled:bg-muted disabled:bg-none disabled:text-muted-foreground disabled:opacity-100 disabled:shadow-none',
        outline:
          'border-border/80 bg-card shadow-control text-foreground hover:bg-accent hover:text-foreground aria-expanded:bg-accent',
        // `group-hover/row:` — inside a hovered table row the row already wears
        // --accent, so repeating it here leaves the button at 1.03:1 against its
        // own background: invisible exactly when the pointer is on it. On a
        // hovered row it steps to --accent-strong instead.
        ghost:
          'hover:bg-accent hover:text-accent-foreground aria-expanded:bg-accent group-hover/row:hover:bg-accent-strong',
        destructive:
          'text-destructive bg-card border-border shadow-control hover:bg-destructive/10',
        // Ghost's chrome (none until hover) with destructive's colour. The
        // inline remove buttons that sit inside a row or field want no box of
        // their own, but still need the red tint on hover rather than ghost's
        // neutral grey — several had been reproducing exactly this by hand.
        'destructive-ghost': 'text-destructive hover:bg-destructive/10 hover:text-destructive',
        link: 'text-primary underline-offset-4 hover:underline',
      },
      size: {
        default: 'h-9 px-4 py-1.5',
        xs: "h-6 gap-1 px-2.5 text-xs [&_svg:not([class*='size-'])]:size-3",
        sm: "h-8 gap-1.5 px-3 py-1 text-base [&_svg:not([class*='size-'])]:size-3.5",
        lg: 'h-11 px-5 py-2 text-base',
        icon: 'size-9',
        'icon-xs': "size-6 [&_svg:not([class*='size-'])]:size-3",
        'icon-sm': 'size-8',
        'icon-lg': 'size-11',
      },
    },
    // A small secondary button sits beside a heading or in a row, where an
    // outline is one frame too many. In a hovered row, which wears the same
    // grey, it turns white.
    compoundVariants: [
      {
        variant: 'outline',
        size: 'sm',
        className:
          'border-transparent bg-secondary shadow-none hover:bg-accent-strong aria-expanded:bg-accent-strong group-hover/row:bg-card',
      },
    ],
    defaultVariants: {
      variant: 'default',
      size: 'default',
    },
  },
)

function Button({
  className,
  variant = 'default',
  size = 'default',
  asChild = false,
  ...props
}: React.ComponentProps<'button'> &
  VariantProps<typeof buttonVariants> & {
    asChild?: boolean
  }) {
  const Comp = asChild ? Slot : 'button'

  return (
    <Comp
      data-slot="button"
      data-variant={variant}
      data-size={size}
      className={cn(buttonVariants({ variant, size, className }))}
      {...props}
    />
  )
}

export { Button, buttonVariants }
