---
"@spree/cli": minor
---

The CLI works with projects built on the Spree base image, `ghcr.io/spree/spree-base`. Such a project runs the published build image in development, so `spree build` pulls the newer base image where it used to rebuild, and `spree eject` and the database setup no longer expect a `build:` section in the compose file. `spree build --production` builds a Dockerfile on the base image from the project root.

`spree upgrade` offers to move a project onto the base image when it reaches Spree 6.1: it replaces `server/Dockerfile` and `docker-compose.dev.yml` (and `docker-compose.yml` in an ejected project) with the stock ones on the base, and changes `ruby file: '.ruby-version'` in the `Gemfile` to accept any patch of that Ruby minor. It asks first, with "no" as the default, because changes you made to those files are not kept; `--yes` leaves them as they are.

`spree dev` says when the registry has a newer build of the base image than the one on your machine, and to run `spree build` to pull it. It asks the registry at most once a day and never delays the start.
