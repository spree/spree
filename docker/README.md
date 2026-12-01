# Spree Docker images

This directory defines `ghcr.io/spree/spree-base`, the image every Spree project builds its own image on. The design and its decisions are in [`docs/plans/6.1-spree-base-image.md`](../docs/plans/6.1-spree-base-image.md); the user-facing guide is [`docs/developer/deployment/docker.mdx`](../docs/developer/deployment/docker.mdx).

| Path | What it is |
| --- | --- |
| `base/Dockerfile` | The base image: a `runtime` target and a `build` target |
| `base/bin/spree-entrypoint` | The entrypoint of both |
| `base/bin/spree-image-build` | The build script shipped in the build variant |
| `base/lines.json` | The Spree majors whose base image is rebuilt, one entry each, with the Ruby and Node version and the git ref it is built from |
| `project/Dockerfile` | The Dockerfile a project uses. spree-starter ships a copy, and `spree upgrade` writes it |
| `project/docker-compose.dev.yml` | The development compose file of a project on the base image. spree-starter ships a copy, and `spree upgrade` writes it (the CLI's copy is in `packages/cli/templates/project/`) |

## The contract

A project's Dockerfile, and a later Spree major, rely on these and nothing else. Do not add to the list without updating the plan.

- The built app lives in `/rails`, the dashboard in `/rails/dashboard`, the seller panel in `/rails/seller-dashboard`, and gems in `/usr/local/bundle`.
- `spree-image-build gems` and `spree-image-build app <context>` build a project.
- The app listens on port 3000 and answers `GET /up`.
- The entrypoint prepares the database before the Rails server starts in production, and installs missing gems before any command outside production.
- The app runs as the `rails` user, uid 1000.

## Building locally

```bash
docker build docker/base --target runtime --build-arg SPREE_LINE=6 -t ghcr.io/spree/spree-base:6
docker build docker/base --target build --build-arg SPREE_LINE=6 -t ghcr.io/spree/spree-base:6-build
```

A project then builds against the local images with `docker build . -f server/Dockerfile`.

## Publishing

`.github/workflows/base-image.yml` builds every entry in `base/lines.json` weekly and when this directory changes. For each entry and architecture it builds both variants, builds a stock Spree image on top from the newest `spree/spree-starter` release of that major, boots it, and checks that it stays up for half a minute. It boots a release, not the starter's `main`, so an unreleased starter commit cannot stop a rebuild; a major with no release yet is booted from `main`. Only when every build passes does it move the major's tag (`6`, `6-build`), add dated tags (`6-202611160323`, `6-202611160323-build`) and attach a build provenance attestation. A pull request runs the same builds and publishes nothing.

There is one base image per Spree major, not per minor: `spree-base:6` serves every 6.x release, and it is built from `main` while `main` is on Spree 6. A fix to this directory therefore lands once, on `main`, and a project whose Spree gems come from `main` builds on the same image. The Ruby minor and the Node major of an entry do not change during the major.

The stock image `ghcr.io/spree/spree` is published by `spree/spree-starter`, from its copy of `project/Dockerfile`.
