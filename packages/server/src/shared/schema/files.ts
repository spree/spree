import { ID_PREFIXES } from '@spree/core'
import { and, eq, notLike, sql } from 'drizzle-orm'
import { bigint, QueryBuilder, snakeCase, timestamp, varchar } from 'drizzle-orm/pg-core'
import { polymorphicId, prefixedId, typeName } from '../../db/columns'

/**
 * The places a file can have on a record, and who can open it. A place that is
 * not listed, such as one a project adds, reads as private.
 */
export const FILE_SLOTS = {
  admin_user: { avatar: 'public' },
  cart: { po_document: 'private' },
  category: { image: 'public', square_image: 'public' },
  claim_line_item: { images: 'private' },
  collection: { image: 'public', square_image: 'public' },
  customer: { avatar: 'public' },
  data_feed_file: { file: 'private' },
  data_request: { export_file: 'private' },
  digital_asset: { attachment: 'private' },
  export: { attachment: 'private' },
  import: { attachment: 'private' },
  invoice: { file: 'private' },
  media: { attachment: 'public', poster: 'public' },
  option_value: { image: 'public' },
  order: { po_document: 'private' },
  order_document: { file: 'private' },
  seller: { cover_photo: 'public', logo: 'public', square_logo: 'public' },
  seller_requirement_submission: { file: 'private' },
  shipping_label: { file: 'private' },
  store: { logo: 'public', mailer_logo: 'public' },
  tax_exemption_certificate: { document: 'private' },
} as const

export type FileVisibility = 'public' | 'private'
type Slots = typeof FILE_SLOTS
type FileSlot = { [Type in keyof Slots]: keyof Slots[Type] }[keyof Slots]

// Active Storage's tables. They stay in this file: the next major replaces them,
// and `files` keeps its shape.
const attachments = snakeCase.table('active_storage_attachments', {
  name: varchar().$type<FileSlot | (string & {})>().notNull(),
  recordType: typeName<keyof Slots>().notNull(),
  recordId: polymorphicId([
    'admin_user',
    'cart',
    'category',
    'claim_line_item',
    'collection',
    'customer',
    'data_feed_file',
    'data_request',
    'digital_asset',
    'export',
    'import',
    'invoice',
    'media',
    'option_value',
    'order',
    'order_document',
    'seller',
    'seller_requirement_submission',
    'shipping_label',
    'store',
    'tax_exemption_certificate',
  ]).notNull(),
  blobId: bigint({ mode: 'number' }).notNull(),
})

const blobs = snakeCase.table('active_storage_blobs', {
  id: bigint({ mode: 'number' }).primaryKey(),
  storeId: prefixedId(ID_PREFIXES.store),
  filename: varchar().notNull(),
  contentType: varchar(),
  byteSize: bigint({ mode: 'number' }).notNull(),
  createdAt: timestamp().notNull(),
})

const isPublic = sql.join(
  Object.entries(FILE_SLOTS).flatMap(([type, slots]) =>
    Object.entries(slots)
      .filter(([, visibility]) => visibility === 'public')
      .map(([slot]) => and(eq(attachments.recordType, type), eq(attachments.name, slot))),
  ),
  sql` or `,
)

/**
 * The files of a record, in the words of the files API. There is no URL: read it
 * from the Admin API.
 */
export const files = new QueryBuilder()
  .select({
    resourceType: attachments.recordType,
    resourceId: attachments.recordId,
    /** Which of the record's files this is: `poster`. */
    slot: attachments.name,
    storeId: blobs.storeId,
    filename: blobs.filename,
    contentType: blobs.contentType,
    byteSize: blobs.byteSize,
    visibility: sql<FileVisibility>`case when ${isPublic} then 'public' else 'private' end`.as(
      'visibility',
    ),
    createdAt: blobs.createdAt,
  })
  .from(attachments)
  .innerJoin(blobs, eq(blobs.id, attachments.blobId))
  // The thumbnails and previews Rails makes of a file are attached to its own records.
  .where(notLike(attachments.recordType, 'ActiveStorage::%'))
  .as('files')
