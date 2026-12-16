// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type CreateOrderDocumentParams = {
  label: string
  /**
   * A `signed_id` from `orders.documents.upload()`. PDF, JPEG, PNG, HEIC or WebP image, Word (.doc,
   * .docx), Excel (.xls, .xlsx), OpenDocument spreadsheet (.ods) or CSV.
   */
  file_signed_id: string
}
