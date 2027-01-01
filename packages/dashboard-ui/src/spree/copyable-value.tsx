import { CopyToClipboardButton } from './copy-to-clipboard-button'

/** A labelled value to paste somewhere else, such as an address or a command. */
export function CopyableValue({
  label,
  help,
  value,
  copyLabel,
}: {
  label: string
  help?: string
  value: string
  copyLabel: string
}) {
  return (
    <div className="flex flex-col gap-2">
      <p className="font-medium text-base">{label}</p>
      {help ? <p className="text-muted-foreground text-xs">{help}</p> : null}
      <div className="flex items-center gap-2 rounded-md bg-muted px-3 py-2">
        <code className="flex-1 truncate font-mono text-xs">{value}</code>
        <CopyToClipboardButton value={value} aria-label={copyLabel} />
      </div>
    </div>
  )
}
