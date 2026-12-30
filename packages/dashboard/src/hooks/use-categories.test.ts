import type { Category } from '@spree/admin-sdk'
import { adminClient } from '@spree/dashboard-core'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { buildForest } from '../components/spree/categories/category-tree-utils'
import { listAllCategories } from './use-categories'

// 1 root, 150 children under it: the children span two pages, and the root
// is on the second one, so a single-page read would promote every child on
// page one to the top level.
const children: Category[] = Array.from(
  { length: 150 },
  (_, index) =>
    ({ id: `ctg_${index}`, name: `C${index}`, parent_id: 'ctg_root', lft: index + 2 }) as Category,
)
const root = { id: 'ctg_root', name: 'Root', parent_id: null, lft: 1 } as Category
const all = [...children, root]

function page(pageNumber: number) {
  const data = all.slice((pageNumber - 1) * 100, pageNumber * 100)
  return { data, meta: { page: pageNumber, pages: 2, count: all.length, limit: 100 } }
}

describe('listAllCategories', () => {
  afterEach(() => vi.restoreAllMocks())

  it('reads every page so the tree nests categories past the first 100', async () => {
    const list = vi
      .spyOn(adminClient.categories, 'list')
      .mockImplementation((params) => Promise.resolve(page(params?.page ?? 1)) as never)

    const result = await listAllCategories()

    expect(list).toHaveBeenCalledTimes(2)
    expect(list).toHaveBeenCalledWith({ page: 1, limit: 100, sort: 'id' })
    expect(list).toHaveBeenCalledWith({ page: 2, limit: 100, sort: 'id' })
    expect(result.data).toHaveLength(151)

    const forest = buildForest(result.data)
    expect(forest.map((node) => node.id)).toEqual(['ctg_root'])
    expect(forest[0].children).toHaveLength(150)
  })
})
