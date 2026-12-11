---
"@spree/cli": patch
---

`spree upgrade` removes the 1.x version from `gem 'image_processing'` in the project's `Gemfile` and updates that gem with Spree. Spree 6.1 needs `image_processing` 2, and projects created before it pin the gem to `~> 1.2`: with that line Bundler kept Spree on 6.0 and reported no error, so the upgrade looked done while nothing had moved.
