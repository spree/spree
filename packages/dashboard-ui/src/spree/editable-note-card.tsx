import { type ReactNode, useEffect, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Button } from '../ui/button'
import { Card, CardAction, CardContent, CardHeader, CardTitle } from '../ui/card'
import { RichTextEditor } from '../ui/rich-text-editor'
import { Textarea } from '../ui/textarea'
import { PencilIcon } from './icons'
import type { OnDemandCardProps } from './on-demand-cards'

/**
 * A note on a record: shown as read-only text, edited in place behind a
 * pencil, and reading "None" while empty.
 *
 * Shared by every note card on an order — the buyer's instructions, the
 * merchant's own working note — so they cannot drift into different shapes.
 * The editor itself comes from the caller, because a plain note and a
 * rich-text one need different ones.
 */
export function EditableNoteCard({
  title,
  editing,
  onEditingChange,
  children,
  editor,
  onSave,
  pending = false,
  readOnly = false,
}: {
  title: string
  editing: boolean
  onEditingChange: (editing: boolean) => void
  /** The read view. Falsy renders the empty state instead. */
  children?: ReactNode
  editor: ReactNode
  onSave: () => void
  pending?: boolean
  /** Shows the note only, with no edit button, for a record nobody may change here. */
  readOnly?: boolean
}) {
  const { t } = useTranslation()

  return (
    <Card>
      <CardHeader>
        <CardTitle>{title}</CardTitle>
        {!readOnly && (
          <CardAction>
            <Button
              // Explicit: a card on the order page sits inside that page's own
              // form, and a button with no type submits it.
              type="button"
              variant="ghost"
              size="icon-sm"
              onClick={() => onEditingChange(!editing)}
              aria-label={t('admin.actions.edit')}
            >
              <PencilIcon className="size-4" />
            </Button>
          </CardAction>
        )}
      </CardHeader>
      <CardContent>
        {editing && !readOnly ? (
          <form
            className="flex flex-col gap-3"
            onSubmit={(event) => {
              // The order page renders its cards inside their own forms —
              // without stopping the bubble the browser submits the outer one.
              event.preventDefault()
              event.stopPropagation()
              onSave()
            }}
          >
            {editor}
            <div className="flex justify-end gap-2">
              <Button
                type="button"
                variant="outline"
                size="sm"
                onClick={() => onEditingChange(false)}
              >
                {t('admin.actions.cancel')}
              </Button>
              <Button type="submit" size="sm" disabled={pending}>
                {pending ? t('admin.actions.saving') : t('admin.actions.save')}
              </Button>
            </div>
          </form>
        ) : (
          (children ?? <p className="text-muted-foreground text-base">{t('admin.common.none')}</p>)
        )}
      </CardContent>
    </Card>
  )
}

/** One note of a record, plain or rich text, that saves on its own. */
export function NoteCard({
  title,
  value,
  richText = false,
  onSave,
  pending,
  readOnly,
  initialEditing = false,
  onOpen,
  onClose,
}: {
  title: string
  /** The saved note. For a rich-text one its HTML, never a plain-text copy, which would lose the formatting on save. */
  value: string
  richText?: boolean
  /** Call `saved` once the note is stored, to close the editor. */
  onSave: (note: string, saved: () => void) => void
  pending?: boolean
  readOnly?: boolean
} & OnDemandCardProps) {
  const [editing, setEditing] = useState(initialEditing)
  const [note, setNote] = useState(value)

  // Track the saved note only while the editor is closed: any change to the
  // record refetches it, and adopting the incoming note mid-edit would throw
  // away what the user is part-way through typing.
  useEffect(() => {
    if (!editing) setNote(value)
  }, [editing, value])

  function changeEditing(next: boolean) {
    setEditing(next)
    if (next) onOpen?.()
    else onClose?.()
  }

  return (
    <EditableNoteCard
      title={title}
      editing={editing}
      onEditingChange={changeEditing}
      editor={
        richText ? (
          <RichTextEditor ariaLabel={title} value={note} onChange={setNote} />
        ) : (
          <Textarea
            aria-label={title}
            value={note}
            onChange={(event) => setNote(event.target.value)}
          />
        )
      }
      pending={pending}
      readOnly={readOnly}
      onSave={() => onSave(note, () => changeEditing(false))}
    >
      {value ? richText ? <NoteHtml html={value} /> : <NoteText value={value} /> : null}
    </EditableNoteCard>
  )
}

/** A plain-text note as it reads when not being edited. */
export function NoteText({ value }: { value: string }) {
  return <p className="whitespace-pre-wrap text-base">{value}</p>
}

/** A rich-text note as it reads when not being edited. */
export function NoteHtml({ html }: { html: string }) {
  return (
    <div
      className="prose prose-sm dark:prose-invert max-w-none text-foreground"
      // biome-ignore lint/security/noDangerouslySetInnerHtml: HTML is sanitized server-side via the rich-text pipeline
      dangerouslySetInnerHTML={{ __html: html }}
    />
  )
}
