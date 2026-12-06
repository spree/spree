import type { ReactNode } from 'react'

const cell = 'col-start-1 row-start-1 inline-flex items-center [gap:inherit]'

/**
 * A button label that can change ("Save" → "Saving…") without resizing the
 * button: every label in `reserve` is laid out invisibly in the same cell,
 * so the box is always as wide as the widest of them.
 */
export function StableLabel({ children, reserve }: { children: ReactNode; reserve: ReactNode[] }) {
  return (
    <span className="inline-grid justify-items-center [gap:inherit]">
      {reserve.map((label, index) => (
        // biome-ignore lint/suspicious/noArrayIndexKey: a fixed list that never reorders
        <span key={index} aria-hidden className={`invisible ${cell}`}>
          {label}
        </span>
      ))}
      <span className={cell}>{children}</span>
    </span>
  )
}
