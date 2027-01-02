import { AuthShell as BaseAuthShell } from '@spree/dashboard-core'
import type { ReactNode } from 'react'
import light from '../../assets/login_sidebar_background.png'
import dark from '../../assets/login_sidebar_background_dark.png'

/** The shared signed-out layout, with Spree's artwork beside the form. */
export function AuthShell({ children }: { children: ReactNode }) {
  return <BaseAuthShell artwork={{ light, dark }}>{children}</BaseAuthShell>
}
