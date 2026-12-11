---
"@spree/cli": minor
---

The CLI works with projects built on the Spree base image, `ghcr.io/spree/spree-base`. Such a project runs the published build image in development, so `spree build` pulls the newer base image where it used to rebuild, and `spree eject` and the database setup no longer expect a `build:` section in the compose file. `spree build --production` builds a Dockerfile on the base image from the project root.

`spree upgrade` moves a project onto the base image when it reaches Spree 6.1: it replaces `server/Dockerfile` and `docker-compose.dev.yml` (and `docker-compose.yml` in an ejected project) with the stock ones on the base, and changes `ruby file: '.ruby-version'` in the `Gemfile` to accept any patch of that Ruby minor. At a terminal it asks first, with yes as the default, and with `--yes` it makes the move, so an upgrade run by a script or a coding agent makes it too. Your versions of the files stay in git, or are saved beside the new ones as `.bak` files when they hold changes you have not committed. `spree upgrade --no-base-image` keeps your own Docker build.

`spree dev` says when the registry has a newer build of the base image than the one on your machine, and to run `spree build` to pull it. It asks the registry at most once a day and never delays the start.
