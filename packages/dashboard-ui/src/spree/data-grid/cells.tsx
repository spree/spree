import {
  type KeyboardEvent,
  type PointerEvent,
  type ReactNode,
  type RefObject,
  useEffect,
  useId,
  useRef,
  useState,
} from 'react'
import { cn } from '../../lib/utils'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '../../ui/select'
import { Switch } from '../../ui/switch'
import { modeFor, useDataGridContext } from './context'
import type { CellCoords } from './types'
import { useStableCellRegistration } from './use-stable-cell-registration'

interface BaseCellProps {
  coords: CellCoords
  ariaLabel: string
}

/** A key that types a character, rather than navigating or running a shortcut. */
function typedCharacter(event: KeyboardEvent<HTMLInputElement>): string | null {
  if (event.ctrlKey || event.metaKey || event.altKey || event.nativeEvent.isComposing) return null
  // Space is left out: it types nothing a cell keeps, and an edit seeded with
  // it commits as a blank — clearing the value the merchant only meant to select.
  if (event.key.length !== 1 || event.key.trim() === '') return null
  return event.key
}

/** Whether a touch that went down at `at` is still the one being handled. */
function isRecent(at: number): boolean {
  return at > 0 && performance.now() - at < 1000
}

/**
 * Focuses a cell's input when it enters edit mode, and returns the handlers
 * that let typing or a tap start that edit.
 *
 * A selected cell's input is read-only so the arrow keys move around the grid,
 * and double-click or Enter turns editing on. Nothing on screen says so: a
 * merchant clicked a price, typed, and nothing happened. A typed character now
 * opens the edit seeded with it, the way a spreadsheet does, with the caret
 * after it rather than selecting it, so the next keystroke appends.
 *
 * A touch screen has neither a keyboard to type with nor a double-click (iOS
 * spends the double tap on zooming), and iOS raises no on-screen keyboard for
 * an input that is read-only when it takes focus. A touch therefore unlocks
 * the input on pointer down, and the edit opens on the focus or click the tap
 * then causes, so the keyboard comes up. The edit opens at the cell's
 * position then rather than at pointer down: blurring the cell being edited
 * can add a row above this one. A touch the browser takes over for scrolling
 * is cancelled and locks the input again.
 */
function useTypeToEdit(
  coords: CellCoords,
  isEditing: boolean,
  inputRef: RefObject<HTMLInputElement | null>,
  setDraft: (draft: string) => void,
) {
  const ctx = useDataGridContext()
  const seededRef = useRef(false)
  // When the touch that may open an edit went down, or 0. A finger slid off
  // before lifting causes neither a click nor a cancel, so the touch counts
  // only briefly rather than until the next focus, which could be the keyboard.
  const tappedAtRef = useRef(0)

  useEffect(() => {
    if (!isEditing) return
    const el = inputRef.current
    // A tap leaves focusing to the browser: iOS raises its keyboard only for
    // the focus the tap itself causes, and one moved here first would leave
    // that focus nothing to do. The tap places the caret too.
    if (el && !isRecent(tappedAtRef.current)) {
      el.focus()
      if (seededRef.current) {
        const end = el.value.length
        el.setSelectionRange(end, end)
      } else {
        el.select()
      }
    }
    seededRef.current = false
    tappedAtRef.current = 0
  }, [isEditing, inputRef])

  return {
    onKeyDown: (event: KeyboardEvent<HTMLInputElement>) => {
      const typed = typedCharacter(event)
      if (typed == null) return
      event.preventDefault()
      seededRef.current = true
      setDraft(typed)
      ctx.setEditing(coords)
    },
    onPointerDown: (event: PointerEvent<HTMLInputElement>) => {
      const el = inputRef.current
      if (isEditing || event.pointerType === 'mouse' || !el) return
      // Set on the element rather than through state: the edit has not
      // started, so the `readOnly` prop stays as it was and React leaves the
      // attribute alone until the edit does start.
      el.readOnly = false
      tappedAtRef.current = performance.now()
    },
    onPointerCancel: () => {
      if (!tappedAtRef.current || isEditing) return
      tappedAtRef.current = 0
      if (inputRef.current) inputRef.current.readOnly = true
    },
    /** The focus a tap causes. */
    onFocus: () => {
      if (isEditing) return
      if (isRecent(tappedAtRef.current)) ctx.setEditing(coords)
      else if (inputRef.current) inputRef.current.readOnly = true
    },
    /** A tap on an input that already had focus causes no focus event. */
    onClick: () => {
      if (isRecent(tappedAtRef.current) && !isEditing) ctx.setEditing(coords)
    },
  }
}

interface NumberCellProps extends BaseCellProps {
  value: number
  onChange: (next: number) => void
  /** Visual hint — e.g. low-stock items get a colored border. */
  intent?: 'default' | 'warning'
}

/** Editable numeric cell. In selection mode the underlying input is
 *  read-only (so arrow keys navigate the grid); in edit mode it accepts
 *  typing and arrow keys move the caret. */
export function NumberCell({
  coords,
  value,
  onChange,
  ariaLabel,
  intent = 'default',
}: NumberCellProps) {
  const ctx = useDataGridContext()
  const inputRef = useRef<HTMLInputElement | null>(null)
  const [draft, setDraft] = useState(value.toString())
  const isSelected = ctx.isSelected(coords)
  const mode = modeFor(ctx.editing, coords)
  const isEditing = mode === 'edit'
  const isFocused = ctx.anchor?.row === coords.row && ctx.anchor?.col === coords.col

  // Resync draft with external value when not editing this cell.
  useEffect(() => {
    if (!isEditing) setDraft(value.toString())
  }, [value, isEditing])

  const startEditing = useTypeToEdit(coords, isEditing, inputRef, setDraft)

  useStableCellRegistration(coords, {
    focus: () => inputRef.current?.focus(),
    read: () => value.toString(),
    write: (next) => {
      const n = Number(next)
      if (!Number.isFinite(n)) return
      onChange(Math.trunc(n))
    },
    canWrite: (next) => next === '' || Number.isFinite(Number(next)),
  })

  function commit() {
    const n = Number(draft)
    if (Number.isFinite(n)) onChange(Math.trunc(n))
    else setDraft(value.toString())
  }

  function onKeyDown(event: KeyboardEvent<HTMLInputElement>) {
    if (!isEditing) {
      // Selection mode: a typed character starts an edit; every other key is
      // forwarded to the grid's navigation by NOT preventing default.
      startEditing.onKeyDown(event)
      return
    }
    // Enter, Tab and Escape inside an input method's composition pick or drop
    // a candidate; they are the IME's, not a commit or a move.
    if (event.nativeEvent.isComposing) return
    if (event.key === 'Enter') {
      event.preventDefault()
      commit()
      ctx.setEditing(null)
      // Move down to mirror Excel.
      // Clamped like arrow navigation: on the last row Enter would otherwise
      // anchor outside the grid, and every arrow key after it would compute
      // from a position that does not exist.
      const next = { row: Math.min(coords.row + 1, ctx.bounds.maxRow), col: coords.col }
      ctx.setAnchor(next)
      ctx.setExtent(next)
      ctx.focusCell(next)
    } else if (event.key === 'Escape') {
      event.preventDefault()
      // Base UI's dialog listens for Escape on the document, so preventing
      // the default is not enough to keep it from closing the sheet behind
      // this cell: the key has to stop here (docs/plans/6.0-volume-pricing.md).
      event.stopPropagation()
      event.nativeEvent.stopImmediatePropagation()
      setDraft(value.toString())
      ctx.setEditing(null)
    } else if (event.key === 'Tab') {
      event.preventDefault()
      commit()
      ctx.setEditing(null)
      const dx = event.shiftKey ? -1 : 1
      const next = { row: coords.row, col: coords.col + dx }
      ctx.setAnchor(next)
      ctx.setExtent(next)
      ctx.focusCell(next)
    }
  }

  return (
    <input
      ref={inputRef}
      type="text"
      inputMode="numeric"
      value={isEditing ? draft : value.toString()}
      readOnly={!isEditing}
      onChange={(e) => setDraft(e.target.value)}
      onFocus={() => {
        ctx.setAnchor(coords)
        ctx.setExtent(coords)
        startEditing.onFocus()
      }}
      onClick={startEditing.onClick}
      onDoubleClick={() => ctx.setEditing(coords)}
      onPointerDown={startEditing.onPointerDown}
      onPointerCancel={startEditing.onPointerCancel}
      onKeyDown={onKeyDown}
      onBlur={() => {
        if (isEditing) {
          commit()
          ctx.setEditing(null)
        }
      }}
      aria-label={ariaLabel}
      className={cn(
        'block h-9 w-full cursor-cell border-0 bg-transparent px-3 text-right tabular-nums outline-none ring-inset transition-colors',
        isSelected && 'bg-blue-500/10',
        isFocused && !isEditing && 'ring-2 ring-blue-500',
        isEditing && 'cursor-text bg-card ring-2 ring-blue-500',
        intent === 'warning' && !isSelected && !isFocused && 'text-(--status-amber-fg)',
      )}
    />
  )
}

interface MoneyCellProps extends BaseCellProps {
  /** Canonical decimal string (`12.50`) coming back from the API, or
   *  `null`/blank for unset. */
  value: string | null
  /** Receives the user's raw, locale-formatted input (`"12,50"`). The caller
   *  normalizes it to canonical and passes that back as `value`, so the cell
   *  always shows what will be saved. `null` only when the user explicitly
   *  blanks the field. */
  onChange: (next: string | null) => void
  /** Currency symbol rendered as a non-editable prefix (`$`, `€`, `kr`, …).
   *  Omit for a plain decimal cell with no prefix. */
  symbol?: string
  /**
   * Locale decimal separator used only for display (canonical `.` →
   * locale char). Default `.`.
   */
  decimal?: string
}

/**
 * Editable money cell. Like `NumberCell` but keeps decimals (no truncation)
 * and renders a currency-symbol prefix. Formats the canonical value with the
 * locale's decimal mark for display and hands the user's raw input to
 * `onChange` for the caller to normalize.
 */
export function MoneyCell({
  coords,
  value,
  onChange,
  symbol,
  decimal = '.',
  ariaLabel,
}: MoneyCellProps) {
  const ctx = useDataGridContext()
  const inputRef = useRef<HTMLInputElement | null>(null)

  const formatDisplay = (v: string | null): string =>
    v == null || v === '' ? '' : v.replace('.', decimal)

  const [draft, setDraft] = useState(formatDisplay(value))
  const isSelected = ctx.isSelected(coords)
  const mode = modeFor(ctx.editing, coords)
  const isEditing = mode === 'edit'
  const isFocused = ctx.anchor?.row === coords.row && ctx.anchor?.col === coords.col

  // Resync draft with external value when not editing.
  // biome-ignore lint/correctness/useExhaustiveDependencies: intentional resync
  useEffect(() => {
    if (!isEditing) setDraft(formatDisplay(value))
  }, [value, isEditing, decimal])

  const startEditing = useTypeToEdit(coords, isEditing, inputRef, setDraft)

  // The wrapping div is what the FillHandle measures and what
  // elementFromPoint hits during a fill drag — register it as the
  // cell's element. The input itself is what we focus.
  const wrapRef = useRef<HTMLDivElement | null>(null)
  useStableCellRegistration(coords, {
    focus: () => inputRef.current?.focus(),
    read: () => formatDisplay(value),
    write: (next) => onChange(next.trim() ? next : null),
    canWrite: () => true,
    getElement: () => wrapRef.current,
  })

  function commit() {
    // Empty string is the only "clear" signal we generate frontend-side.
    onChange(draft.trim() ? draft : null)
  }

  function onKeyDown(event: KeyboardEvent<HTMLInputElement>) {
    if (!isEditing) {
      startEditing.onKeyDown(event)
      return
    }
    // Enter, Tab and Escape inside an input method's composition pick or drop
    // a candidate; they are the IME's, not a commit or a move.
    if (event.nativeEvent.isComposing) return
    if (event.key === 'Enter') {
      event.preventDefault()
      commit()
      ctx.setEditing(null)
      // Clamped like arrow navigation: on the last row Enter would otherwise
      // anchor outside the grid, and every arrow key after it would compute
      // from a position that does not exist.
      const next = { row: Math.min(coords.row + 1, ctx.bounds.maxRow), col: coords.col }
      ctx.setAnchor(next)
      ctx.setExtent(next)
      ctx.focusCell(next)
    } else if (event.key === 'Escape') {
      event.preventDefault()
      // Base UI's dialog listens for Escape on the document, so preventing
      // the default is not enough to keep it from closing the sheet behind
      // this cell: the key has to stop here (docs/plans/6.0-volume-pricing.md).
      event.stopPropagation()
      event.nativeEvent.stopImmediatePropagation()
      setDraft(formatDisplay(value))
      ctx.setEditing(null)
    } else if (event.key === 'Tab') {
      event.preventDefault()
      commit()
      ctx.setEditing(null)
      const dx = event.shiftKey ? -1 : 1
      const next = { row: coords.row, col: coords.col + dx }
      ctx.setAnchor(next)
      ctx.setExtent(next)
      ctx.focusCell(next)
    }
  }

  return (
    <div
      ref={wrapRef}
      className={cn(
        'flex h-9 w-full items-center transition-colors',
        isSelected && 'bg-blue-500/10',
        isFocused && !isEditing && 'ring-2 ring-blue-500 ring-inset',
        isEditing && 'bg-card ring-2 ring-blue-500 ring-inset',
      )}
    >
      {symbol != null && (
        <span
          className="pl-3 text-muted-foreground pointer-events-none select-none tabular-nums"
          aria-hidden
        >
          {symbol}
        </span>
      )}
      <input
        ref={inputRef}
        type="text"
        inputMode="decimal"
        value={isEditing ? draft : formatDisplay(value)}
        readOnly={!isEditing}
        onChange={(e) => setDraft(e.target.value)}
        onFocus={() => {
          ctx.setAnchor(coords)
          ctx.setExtent(coords)
          startEditing.onFocus()
        }}
        onClick={startEditing.onClick}
        onDoubleClick={() => ctx.setEditing(coords)}
        onPointerDown={startEditing.onPointerDown}
        onPointerCancel={startEditing.onPointerCancel}
        onKeyDown={onKeyDown}
        onBlur={() => {
          if (isEditing) {
            commit()
            ctx.setEditing(null)
          }
        }}
        aria-label={ariaLabel}
        className={cn(
          'block h-9 w-full cursor-cell border-0 bg-transparent pr-3 text-right tabular-nums outline-none',
          symbol != null ? 'pl-1' : 'pl-3',
          isEditing && 'cursor-text',
        )}
      />
    </div>
  )
}

/** Editable decimal cell — `MoneyCell` without the currency prefix. Keeps
 *  decimals (unlike `NumberCell`, which truncates to integers); for
 *  measurements like weight and dimensions. */
export function DecimalCell(props: Omit<MoneyCellProps, 'symbol'>) {
  return <MoneyCell {...props} />
}

interface TextCellProps extends BaseCellProps {
  value: string | null
  /** Receives the user's raw input; `null` when the field is blanked. */
  onChange: (next: string | null) => void
}

/** Editable free-text cell (SKU, barcode, …). Left-aligned; ships the raw
 *  input on commit, `null` when blanked. */
export function TextCell({ coords, value, onChange, ariaLabel }: TextCellProps) {
  const ctx = useDataGridContext()
  const inputRef = useRef<HTMLInputElement | null>(null)
  const [draft, setDraft] = useState(value ?? '')
  const isSelected = ctx.isSelected(coords)
  const mode = modeFor(ctx.editing, coords)
  const isEditing = mode === 'edit'
  const isFocused = ctx.anchor?.row === coords.row && ctx.anchor?.col === coords.col

  // Resync draft with external value when not editing.
  useEffect(() => {
    if (!isEditing) setDraft(value ?? '')
  }, [value, isEditing])

  const startEditing = useTypeToEdit(coords, isEditing, inputRef, setDraft)

  const wrapRef = useRef<HTMLDivElement | null>(null)
  useStableCellRegistration(coords, {
    focus: () => inputRef.current?.focus(),
    read: () => value ?? '',
    write: (next) => onChange(next.trim() ? next : null),
    canWrite: () => true,
    getElement: () => wrapRef.current,
  })

  function commit() {
    onChange(draft.trim() ? draft : null)
  }

  function onKeyDown(event: KeyboardEvent<HTMLInputElement>) {
    if (!isEditing) {
      startEditing.onKeyDown(event)
      return
    }
    // Enter, Tab and Escape inside an input method's composition pick or drop
    // a candidate; they are the IME's, not a commit or a move.
    if (event.nativeEvent.isComposing) return
    if (event.key === 'Enter') {
      event.preventDefault()
      commit()
      ctx.setEditing(null)
      // Clamped like arrow navigation: on the last row Enter would otherwise
      // anchor outside the grid, and every arrow key after it would compute
      // from a position that does not exist.
      const next = { row: Math.min(coords.row + 1, ctx.bounds.maxRow), col: coords.col }
      ctx.setAnchor(next)
      ctx.setExtent(next)
      ctx.focusCell(next)
    } else if (event.key === 'Escape') {
      event.preventDefault()
      // Base UI's dialog listens for Escape on the document, so preventing
      // the default is not enough to keep it from closing the sheet behind
      // this cell: the key has to stop here (docs/plans/6.0-volume-pricing.md).
      event.stopPropagation()
      event.nativeEvent.stopImmediatePropagation()
      setDraft(value ?? '')
      ctx.setEditing(null)
    } else if (event.key === 'Tab') {
      event.preventDefault()
      commit()
      ctx.setEditing(null)
      const dx = event.shiftKey ? -1 : 1
      const next = { row: coords.row, col: coords.col + dx }
      ctx.setAnchor(next)
      ctx.setExtent(next)
      ctx.focusCell(next)
    }
  }

  return (
    <div
      ref={wrapRef}
      className={cn(
        'flex h-9 w-full items-center transition-colors',
        isSelected && 'bg-blue-500/10',
        isFocused && !isEditing && 'ring-2 ring-blue-500 ring-inset',
        isEditing && 'bg-card ring-2 ring-blue-500 ring-inset',
      )}
    >
      <input
        ref={inputRef}
        type="text"
        value={isEditing ? draft : (value ?? '')}
        readOnly={!isEditing}
        onChange={(e) => setDraft(e.target.value)}
        onFocus={() => {
          ctx.setAnchor(coords)
          ctx.setExtent(coords)
          startEditing.onFocus()
        }}
        onClick={startEditing.onClick}
        onDoubleClick={() => ctx.setEditing(coords)}
        onPointerDown={startEditing.onPointerDown}
        onPointerCancel={startEditing.onPointerCancel}
        onKeyDown={onKeyDown}
        onBlur={() => {
          if (isEditing) {
            commit()
            ctx.setEditing(null)
          }
        }}
        aria-label={ariaLabel}
        className={cn(
          'block h-9 w-full cursor-cell border-0 bg-transparent px-3 outline-none',
          isEditing && 'cursor-text',
        )}
      />
    </div>
  )
}

interface SwitchCellProps extends BaseCellProps {
  value: boolean
  onChange: (next: boolean) => void
}

/** Boolean cell. Space toggles; there's no separate edit mode because the
 *  switch is a single-action control. */
export function SwitchCell({ coords, value, onChange, ariaLabel }: SwitchCellProps) {
  const ctx = useDataGridContext()
  const wrapRef = useRef<HTMLDivElement | null>(null)
  const isSelected = ctx.isSelected(coords)
  const isFocused = ctx.anchor?.row === coords.row && ctx.anchor?.col === coords.col

  useStableCellRegistration(coords, {
    focus: () => wrapRef.current?.focus(),
    read: () => (value ? 'true' : 'false'),
    write: (next) => {
      const lower = next.toLowerCase().trim()
      if (lower === 'true' || lower === '1' || lower === 'yes') onChange(true)
      else if (lower === 'false' || lower === '0' || lower === 'no' || lower === '') onChange(false)
    },
    canWrite: (next) =>
      ['', 'true', 'false', '1', '0', 'yes', 'no'].includes(next.toLowerCase().trim()),
  })

  function onKeyDown(event: KeyboardEvent<HTMLDivElement>) {
    if (event.key === ' ' || event.key === 'Enter') {
      event.preventDefault()
      onChange(!value)
    }
  }

  return (
    <div
      ref={wrapRef}
      tabIndex={0}
      role="switch"
      aria-checked={value}
      aria-label={ariaLabel}
      onFocus={() => {
        ctx.setAnchor(coords)
        ctx.setExtent(coords)
      }}
      onKeyDown={onKeyDown}
      className={cn(
        'flex h-9 w-full cursor-cell items-center px-3 outline-none ring-inset transition-colors',
        isSelected && 'bg-blue-500/10',
        isFocused && 'ring-2 ring-blue-500',
      )}
    >
      <Switch checked={value} onCheckedChange={onChange} aria-hidden tabIndex={-1} />
    </div>
  )
}

interface SelectCellProps<V extends string> extends BaseCellProps {
  value: V | null
  /** `null` when the cell is cleared (Delete key, or pasting a blank). */
  onChange: (next: V | null) => void
  /**
   * `label` is what the cell shows and what a pasted value matches against, so
   * it stays the plain name. `hint` is extra detail shown only in the open
   * list — a size, a code — for telling similar options apart.
   */
  options: ReadonlyArray<{ value: V; label: string; hint?: string }>
  /** Shown when value is null — e.g. "—" for "inherit the default". */
  nullLabel?: string
}

/** Cell for fixed-option pickers. Enter opens the Select; arrow keys inside
 *  the open Select navigate options (Base UI default). Esc closes. Pasted
 *  values match by option value or label; blanks clear to null. */
export function SelectCell<V extends string>({
  coords,
  value,
  onChange,
  options,
  nullLabel,
  ariaLabel,
}: SelectCellProps<V>) {
  const ctx = useDataGridContext()
  const triggerRef = useRef<HTMLButtonElement | null>(null)
  const isSelected = ctx.isSelected(coords)
  const isFocused = ctx.anchor?.row === coords.row && ctx.anchor?.col === coords.col
  const id = useId()

  const matchOption = (raw: string) => {
    const needle = raw.trim()
    return options.find((o) => o.value === needle || o.label === needle)
  }

  useStableCellRegistration(coords, {
    focus: () => triggerRef.current?.focus(),
    read: () => value ?? '',
    write: (next) => {
      if (next.trim() === '') {
        onChange(null)
        return
      }
      const match = matchOption(next)
      if (match) onChange(match.value)
    },
    canWrite: (next) => next.trim() === '' || matchOption(next) !== undefined,
  })

  return (
    <Select items={options} value={value ?? ''} onValueChange={(v) => onChange((v || null) as V)}>
      <SelectTrigger
        ref={triggerRef}
        id={id}
        aria-label={ariaLabel}
        onFocus={() => {
          ctx.setAnchor(coords)
          ctx.setExtent(coords)
        }}
        className={cn(
          // Strip the Select's standard chrome so the cell reads as a flat
          // grid slot. The cell's own ring/bg comes from below.
          'h-9 min-h-0 w-full cursor-cell rounded-none border-0 bg-transparent px-3 text-base shadow-none ring-inset transition-colors focus:border-0 focus:shadow-none',
          isSelected && 'bg-blue-500/10',
          isFocused && 'ring-2 ring-blue-500',
        )}
      >
        <SelectValue>
          {(v) => options.find((o) => o.value === v)?.label ?? nullLabel ?? ''}
        </SelectValue>
      </SelectTrigger>
      <SelectContent>
        {options.map((opt) => (
          <SelectItem key={opt.value} value={opt.value}>
            {opt.hint ? (
              <span className="flex w-full items-baseline justify-between gap-4">
                <span>{opt.label}</span>
                <span className="text-xs text-muted-foreground tabular-nums">{opt.hint}</span>
              </span>
            ) : (
              opt.label
            )}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  )
}

interface ReadOnlyCellProps {
  children: ReactNode
  className?: string
}

/** Plain non-editable cell — first column of a row (e.g. label / link).
 *  Not registered with the grid, so Tab/arrows skip it. */
export function ReadOnlyCell({ children, className }: ReadOnlyCellProps) {
  return (
    <div className={cn('flex min-h-9 items-center px-3 py-1.5 text-base leading-tight', className)}>
      {children}
    </div>
  )
}
