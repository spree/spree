import { Pagination } from '@spree/dashboard-ui'
import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it } from 'vitest'

function pageButtons(page: number, pages: number) {
  const html = renderToStaticMarkup(
    <Pagination
      meta={{
        page,
        pages,
        limit: 10,
        count: pages * 10,
        from: 1,
        to: 10,
        previous: page > 1 ? page - 1 : null,
        next: page < pages ? page + 1 : null,
      }}
      onPageChange={() => {}}
    />,
  )
  return [...html.matchAll(/>(\d+|…)<\/(?:button|span)>/g)].map((match) => match[1]).join(' ')
}

describe('Pagination', () => {
  it('offers every page of a short list', () => {
    expect(pageButtons(2, 7)).toBe('1 2 3 4 5 6 7')
  })

  it.each([
    [1, '1 2 3 4 5 … 20'],
    [4, '1 2 3 4 5 … 20'],
    [5, '1 … 4 5 6 … 20'],
    [16, '1 … 15 16 17 … 20'],
    [17, '1 … 16 17 18 19 20'],
    [20, '1 … 16 17 18 19 20'],
  ])('keeps both ends and the neighbours of page %i in reach', (page, expected) => {
    expect(pageButtons(page, 20)).toBe(expected)
  })
})
