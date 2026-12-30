import assert from 'node:assert/strict'
import { test } from 'node:test'
import { findOffScale } from './design-scale.mts'

const names = (source: string, options?: { spacing?: boolean }) =>
  findOffScale(source, options).map((finding) => finding.className)

test('reports half steps and made-up spacing, behind variants too', () => {
  assert.deepEqual(names('"gap-1.5 lg:px-2.5 -mx-1.5 [&>svg]:p-3.5 mt-[7px]"'), [
    'gap-1.5',
    'px-2.5',
    '-mx-1.5',
    'p-3.5',
    'mt-[7px]',
  ])
})

test('accepts whole steps, the 2px nudge and measured offsets', () => {
  assert.deepEqual(
    names('"gap-2 mt-0.5 px-12 size-3.5 pt-[env(safe-area-inset-top)] mt-[calc(1rem+2px)]"'),
    [],
  )
})

test('reports type and corners outside the scale', () => {
  assert.deepEqual(names('"text-[11px] font-bold rounded-[10px] rounded-t-[2px] font-semibold"'), [
    'text-[11px]',
    'font-bold',
    'rounded-[10px]',
  ])
})

test('leaves a control’s own padding alone', () => {
  assert.deepEqual(names('"px-2.5 font-bold"', { spacing: false }), ['font-bold'])
})
