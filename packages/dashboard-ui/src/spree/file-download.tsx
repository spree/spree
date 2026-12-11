import { cn } from '../lib/utils'
import {
  Attachment,
  AttachmentContent,
  AttachmentDescription,
  AttachmentMedia,
  AttachmentTitle,
  AttachmentTrigger,
} from '../ui/attachment'
import { Tooltip, TooltipContent, TooltipTrigger } from '../ui/tooltip'
import { FileTypeIcon } from './file-type-icon'

/** The short format name shown under a file: the extension, else the MIME subtype. */
export function fileFormatLabel(filename?: string | null, contentType?: string | null) {
  const extension = filename?.match(/\.([a-z0-9]{1,8})$/i)?.[1]
  if (extension) return extension.toUpperCase()
  const subtype = contentType?.split('/')[1]?.split(/[;+.-]/)[0]
  return subtype && subtype !== 'octet' ? subtype.toUpperCase() : null
}

export function formatFileSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
  // Digital products are sold in gigabytes — sample packs, video, disk images.
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(1)} GB`
}

/**
 * A stored file shown as an attachment: its type icon, its name (or a title
 * such as an invoice number), and its format and size. The whole chip is the
 * download button, so it reads as a file to fetch rather than a link to a page.
 */
export function FileDownload({
  filename,
  contentType,
  byteSize,
  title,
  downloadLabel,
  onDownload,
  className,
}: {
  filename?: string | null
  contentType?: string | null
  byteSize?: number | null
  /** Shown instead of the file name. */
  title?: string
  /** Accessible name of the download button, e.g. "Download INV-0001". */
  downloadLabel: string
  onDownload: () => void
  className?: string
}) {
  const details = [
    fileFormatLabel(filename, contentType),
    byteSize ? formatFileSize(byteSize) : null,
  ].filter(Boolean)

  return (
    <Attachment
      size="sm"
      data-slot="file-download"
      className={cn(
        'w-fit max-w-72 has-[button:focus-visible]:ring-2 has-[button:focus-visible]:ring-ring/50',
        className,
      )}
    >
      <AttachmentMedia>
        <FileTypeIcon filename={filename} contentType={contentType} />
      </AttachmentMedia>
      <AttachmentContent>
        <AttachmentTitle>{title ?? filename}</AttachmentTitle>
        {details.length > 0 && <AttachmentDescription>{details.join(' · ')}</AttachmentDescription>}
      </AttachmentContent>
      {/* The title truncates, so the full file name is one hover or focus away. */}
      <Tooltip>
        <TooltipTrigger asChild>
          <AttachmentTrigger
            className="cursor-pointer"
            aria-label={downloadLabel}
            onClick={onDownload}
          />
        </TooltipTrigger>
        <TooltipContent>{filename ?? title}</TooltipContent>
      </Tooltip>
    </Attachment>
  )
}
