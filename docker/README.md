# Spree Docker images

This directory defines `ghcr.io/spree/spree-base`, the image every Spree project builds its own image on. The design and its decisions are in [`docs/plans/6.1-spree-base-image.md`](../docs/plans/6.1-spree-base-image.md); the user-facing guide is [`docs/developer/deployment/docker.mdx`](../docs/developer/deployment/docker.mdx).

| Path | What it is |
| --- | --- |
| `base/Dockerfile` | The base image: a `runtime` target and a `build` target |
| `base/bin/spree-entrypoint` | The entrypoint of both |
| `base/bin/spree-image-build` | The build script shipped in the build variant |
| `base/lines.json` | The Spree majors whose base image is rebuilt, one entry each, with the Ruby and Node version, the `@spree/cli` range, and the git ref it is built from |
| `project/Dockerfile` | The Dockerfile a project uses. spree-starter ships a copy, and `spree upgrade` writes it |
| `project/docker-compose.dev.yml` | The development compose file of a project on the base image. spree-starter ships a copy, and `spree upgrade` writes it (the CLI's copy is in `packages/cli/templates/project/`) |

## The contract

A project's Dockerfile, and a later Spree major, rely on these and nothing else. Do not add to the list without updating the plan.

- The built app lives in `/rails`, the dashboard in `/rails/dashboard`, the seller panel in `/rails/seller-dashboard`, and gems in `/usr/local/bundle`.
- `spree-image-build gems` and `spree-image-build app <context>` build a project.
- The app listens on port 3000 and answers `GET /up`.
- The entrypoint prepares the database before the Rails server starts in production, and installs missing gems before any command outside production.
- The app runs as the `rails` user, uid 1000.
- `spree` is on the path, with `SPREE_CLI_RUNNER=direct` set, and its operations commands (`migrate`, `migrate:status`, `migrate:rollback`, `task`, `upgrade`, `console`, `seed`, `exec`) run against the app in `/rails`. They keep working across every CLI release of the major.

## Building locally

```bash
docker build docker/base --target runtime --build-arg SPREE_LINE=6 -t ghcr.io/spree/spree-base:6
docker build docker/base --target build --build-arg SPREE_LINE=6 -t ghcr.io/spree/spree-base:6-build
```

A project then builds against the local images with `docker build . -f server/Dockerfile`.

## Publishing

`.github/workflows/base-image.yml` builds the entries in `base/lines.json`. For each entry and architecture it builds both variants, builds a stock Spree image on top from the newest `spree/spree-starter` release of that major, boots it, and checks that it stays up for half a minute. It also checks that `spree --version` runs in the runtime image and that `spree migrate:status` succeeds inside the booted stock app. Only when every build passes does it move the line's tag, add a dated tag (`6-202611160323`, `6-202611160323-build`) and attach a build provenance attestation. A pull request builds every entry from its own definition and publishes nothing.

There are two kinds of entry:

- **A Spree major (`6`).** `spree-base:6` serves every 6.x release. It is built from the newest Spree 6 release: when a release is published (the workflow follows the release workflow), and weekly. A change to this directory reaches it with the next Spree release. Projects on a release use it. The Ruby minor and the Node major of the entry do not change during the major.
- **`edge`.** Built from `main` on every merge that changes the base or the CLI, and weekly. It carries the CLI built from `main`; a major's line installs the newest CLI release in its range from npm, and a pull request, or a manual run from another branch, carries the CLI built from its own checkout. A change to this directory reaches it at once. Projects whose Spree gems come from `main` use it, and it is where a base change is tried before a release ships it. Its build script takes a project on any Spree major.

The stock image `ghcr.io/spree/spree` is published by `spree/spree-starter`, from its copy of `project/Dockerfile`.
