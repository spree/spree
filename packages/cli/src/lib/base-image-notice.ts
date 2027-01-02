import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execa } from 'execa'

// A floating base image tag in the active compose file (`6-build`, `edge-build`). A dated
// tag (`6-202611160323-build`) is a pin and never changes, so it is not checked.
const FLOATING_TAG = /^\s*image:\s*["']?ghcr\.io\/spree\/spree-base:((?:\d+|edge)-build)["']?\s*$/m

// The registry is asked at most once a day; in between, the answer it gave
// is compared with the local image, so the notice keeps showing until the
// newer image is pulled.
const CHECK_EVERY_MS = 24 * 60 * 60 * 1000

interface CheckCache {
  [tag: string]: { checkedAt: number; digest: string }
}

export interface NoticeOptions {
  now?: number
  cacheFile?: string
  fetch?: typeof fetch
  localDigests?: (image: string) => Promise<string[]>
}

function defaultCacheFile(): string {
  const base = process.env.XDG_CACHE_HOME || path.join(os.homedir(), '.cache')
  return path.join(base, 'spree', 'base-image-check.json')
}

function readCache(file: string): CheckCache {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf-8')) as CheckCache
  } catch {
    return {}
  }
}

function writeCache(file: string, cache: CheckCache): void {
  try {
    fs.mkdirSync(path.dirname(file), { recursive: true })
    fs.writeFileSync(file, JSON.stringify(cache))
  } catch {
    // A notice is a convenience: a cache that cannot be written only means
    // the registry is asked again next time.
  }
}

// The digests the local copy of an image was pulled under, or none when the
// image is not on this machine.
async function dockerDigests(image: string): Promise<string[]> {
  const result = await execa(
    'docker',
    ['image', 'inspect', '--format', '{{join .RepoDigests "\\n"}}', image],
    { reject: false, timeout: 5000 },
  )
  if (result.exitCode !== 0) return []
  return result.stdout
    .split('\n')
    .map((line) => line.split('@')[1])
    .filter((digest): digest is string => Boolean(digest))
}

// The digest the registry serves for a tag. Anonymous: the image is public.
async function registryDigest(tag: string, fetchFn: typeof fetch): Promise<string | undefined> {
  const signal = AbortSignal.timeout(3000)
  const auth = await fetchFn(
    'https://ghcr.io/token?scope=repository:spree/spree-base:pull&service=ghcr.io',
    { signal },
  )
  if (!auth.ok) return undefined
  const { token } = (await auth.json()) as { token?: string }
  if (!token) return undefined
  const manifest = await fetchFn(`https://ghcr.io/v2/spree/spree-base/manifests/${tag}`, {
    method: 'HEAD',
    signal,
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: [
        'application/vnd.oci.image.index.v1+json',
        'application/vnd.docker.distribution.manifest.list.v2+json',
      ].join(', '),
    },
  })
  if (!manifest.ok) return undefined
  return manifest.headers.get('docker-content-digest') ?? undefined
}

/**
 * A one-line notice when the registry has a newer build of the base image the
 * project's development container runs, or undefined. Never throws and never
 * waits more than a few seconds: a notice must not get in the way of a command.
 */
export async function newerBaseImageNotice(
  projectDir: string,
  options: NoticeOptions = {},
): Promise<string | undefined> {
  try {
    const compose = fs.readFileSync(path.join(projectDir, 'docker-compose.yml'), 'utf-8')
    const tag = compose.match(FLOATING_TAG)?.[1]
    if (!tag) return undefined

    const image = `ghcr.io/spree/spree-base:${tag}`
    const local = await (options.localDigests ?? dockerDigests)(image)
    // Nothing to compare: the first `docker compose up` pulls the newest one.
    if (local.length === 0) return undefined

    const now = options.now ?? Date.now()
    const cacheFile = options.cacheFile ?? defaultCacheFile()
    const cache = readCache(cacheFile)
    let remote = cache[tag]
    if (!remote || now - remote.checkedAt > CHECK_EVERY_MS) {
      const digest = await registryDigest(tag, options.fetch ?? fetch)
      if (!digest) return undefined
      remote = { checkedAt: now, digest }
      writeCache(cacheFile, { ...cache, [tag]: remote })
    }

    if (local.includes(remote.digest)) return undefined
    return (
      `A newer Spree base image (${image}) is available, with operating system, Ruby and Node.js fixes. ` +
      'Run `spree build` to pull it, and rebuild and deploy your production image to ship it.'
    )
  } catch {
    return undefined
  }
}
