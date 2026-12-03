---
"@spree/dashboard": patch
"@spree/dashboard-core": patch
"@spree/dashboard-ui": patch
---

The dashboard holds still while it loads: the settings sidebar no longer slides shut on a cold load, the phone top bar's buttons stay put, and loading placeholders match the size of what replaces them. Long product names wrap instead of pushing columns off the table, rows with many tags show three and a "+N" badge, counts use thousands separators, and initials handle emoji and suffixes like "III". On phones the app now respects the notch, skips the tap flash and double-tap delay, and colours the status bar to match the theme.
