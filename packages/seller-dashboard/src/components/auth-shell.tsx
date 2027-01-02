import { AuthShell as BaseAuthShell } from '@spree/dashboard-core'
import type { ReactNode } from 'react'
import light from '../assets/login_sidebar_background.png'
import dark from '../assets/login_sidebar_background_dark.png'

/** The shared signed-out layout. The artwork carries no logo: the panel is the marketplace's. */
export function AuthShell({ children }: { children: ReactNode }) {
  return <BaseAuthShell artwork={{ light, dark }}>{children}</BaseAuthShell>
}

/** The title of a signed-out page, and the line under it. */
export function AuthHeading({ title, subtitle }: { title: string; subtitle: string }) {
  return (
    <div className="flex flex-col gap-2">
      <h1 className="font-bold text-2xl">{title}</h1>
      <p className="text-base text-muted-foreground">{subtitle}</p>
    </div>
  )
}
