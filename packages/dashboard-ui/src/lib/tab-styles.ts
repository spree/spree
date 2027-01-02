/**
 * The two surfaces of a segmented control: a pale capsule, and the white pill
 * that marks the chosen option. Shared by `Tabs`, page tabs and the theme
 * switch.
 */
export const tabTrackClassName =
  'rounded-full bg-track-recessed p-1 shadow-[inset_0_0_0_1px_var(--border-subtle)]'

// A soft lift and no outline. Dark surfaces show height by their fill, so
// there the pill is a lighter step and casts nothing.
export const tabPillClassName =
  'bg-card shadow-[0_1px_3px_rgb(0_0_0/0.08),0_0_1px_rgb(0_0_0/0.08)] dark:bg-accent-strong dark:shadow-none'
