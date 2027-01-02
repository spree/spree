import type { KeyboardEvent } from 'react'

/**
 * `onKeyDown` for a textarea: Cmd+Enter (Ctrl+Enter off a Mac) submits its
 * form, as the form's own submit button would, while Enter keeps adding lines.
 *
 *   <Textarea onKeyDown={submitOnModEnter} />
 */
export function submitOnModEnter(event: KeyboardEvent<HTMLTextAreaElement>) {
  if (event.key !== 'Enter' || !(event.metaKey || event.ctrlKey) || event.nativeEvent.isComposing)
    return
  event.preventDefault()
  event.currentTarget.form?.requestSubmit()
}
