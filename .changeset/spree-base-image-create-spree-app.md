---
"create-spree-app": patch
---

The agent instructions of a new project say that Spree images are published only at `ghcr.io/spree`, and that nothing on Docker Hub is official.

They also say that Docker keeps a cached base image until it pulls, that production images are built with `docker build --pull`, and to tell the developer when `spree dev` reports a newer base image.
