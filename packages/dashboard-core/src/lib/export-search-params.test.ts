import { describe, expect, it } from 'vitest'
import { exportSearchParams, pinnedRansackParams } from './export-search-params'
import type { ColumnDef } from './table-registry'

const columns: ColumnDef[] = [
  { key: 'email', label: 'Email' },
  { key: 'anonymized', label: 'Erased', filterType: 'boolean', ransackScope: true },
]

describe('pinnedRansackParams', () => {
  it('keeps the predicates and drops paging, sorting and expansion', () => {
    expect(
      pinnedRansackParams({
        complete: 1,
        email_present: 1,
        expand: ['channel'],
        page: 2,
        limit: 25,
        sort: '-created_at',
        fields: 'id',
        skipped: undefined,
      }),
    ).toEqual({ complete: 1, email_present: 1 })
  })

  it('is empty without params', () => {
    expect(pinnedRansackParams()).toEqual({})
  })
})

describe('exportSearchParams', () => {
  it('sends the pinned params, the filters and the search together', () => {
    expect(
      exportSearchParams({
        pinnedParams: { email_present: 1, expand: ['customer'] },
        filters: [{ id: '1', field: 'email', operator: 'end', value: 'example.com' }],
        columns,
        search: ' ada ',
        searchParam: 'email_cont',
      }),
    ).toEqual({ email_present: 1, email_end: 'example.com', email_cont: 'ada' })
  })

  it('lets a filter on the search param override the search, as the list does', () => {
    expect(
      exportSearchParams({
        filters: [{ id: '1', field: 'email', operator: 'cont', value: 'example.com' }],
        columns,
        search: 'ada',
        searchParam: 'email_cont',
      }),
    ).toEqual({ email_cont: 'example.com' })
  })

  it('lets a filter on a pinned param override it, as the list does', () => {
    expect(
      exportSearchParams({
        pinnedParams: { anonymized: 'false' },
        filters: [{ id: '1', field: 'anonymized', operator: 'eq', value: 'true' }],
        columns,
        search: '',
        searchParam: 'search',
      }),
    ).toEqual({ anonymized: 'true' })
  })
})
