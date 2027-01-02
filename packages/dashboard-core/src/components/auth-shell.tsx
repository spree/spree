import { useTheme } from '@spree/dashboard-ui'
import type { ReactNode } from 'react'

/**
 * Two-column layout for the pages a signed-out person sees: the form on the
 * left, and the app's artwork beside it, hidden below the `lg` breakpoint.
 */
export function AuthShell({
  children,
  artwork,
}: {
  children: ReactNode
  artwork: { light: string; dark: string }
}) {
  // `resolved` rather than a CSS `prefers-color-scheme` swap, so the artwork
  // follows an explicit theme choice too — not just the OS setting.
  const { resolved } = useTheme()

  return (
    <div className="grid min-h-svh lg:grid-cols-2">
      <div className="flex flex-col gap-6 bg-background p-6 md:p-10">
        <div className="flex flex-1 items-center justify-center">
          <div className="flex w-full max-w-sm flex-col gap-6">{children}</div>
        </div>
      </div>
      <div className="relative hidden border-l bg-muted lg:block">
        <img
          src={resolved === 'dark' ? artwork.dark : artwork.light}
          alt=""
          className="absolute inset-0 h-full w-full object-cover"
        />
      </div>
    </div>
  )
}
