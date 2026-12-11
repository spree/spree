---
"@spree/dashboard-ui": patch
---

`AlertTitle`, `AlertDescription` and `ExternalLink` style their links with the `link` utility, so links inside alerts and external links get the hover underline and focus ring. New `FileDownload` shows a stored file as an attachment (type icon, name or title, format and size, download arrow) whose whole chip downloads it; `formatFileSize` and `fileFormatLabel` are exported alongside it.
