import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { hasDashboardApp, startDashboardDevServer } from '../src/dashboard-server.js'

// Whether a process still runs. A killed process whose parent died first
// stays a zombie until its new parent reaps it, and signal 0 still reaches a
// zombie, so ps decides: it exits 1 for a reaped pid and reports Z for a
// zombie. Any other failure (no ps at all) is rethrown, not read as stopped.
function running(pid: number): boolean {
  try {
    return !execFileSync('ps', ['-o', 'stat=', '-p', String(pid)], { encoding: 'utf8' })
      .trim()
      .startsWith('Z')
  } catch (error) {
    if ((error as { status?: number }).status === 1) return false
    throw error
  }
}

// The classic (no-dashboard) flow must be a strict no-op: no spawn, no
// output beyond a hint, nothing returned that dev/init would manage.
describe('dashboard-server gating', () => {
  let projectDir: string

  beforeEach(() => {
    projectDir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-dash-server-'))
  })

  afterEach(() => {
    fs.rmSync(projectDir, { recursive: true, force: true })
  })

  it('hasDashboardApp is false without apps/dashboard', () => {
    expect(hasDashboardApp(projectDir)).toBe(false)
  })

  it('startDashboardDevServer returns null without apps/dashboard', () => {
    expect(startDashboardDevServer(projectDir)).toBeNull()
  })

  it('returns null (skip, not crash) when dependencies are not installed', () => {
    const dashboardDir = path.join(projectDir, 'apps', 'dashboard')
    fs.mkdirSync(dashboardDir, { recursive: true })
    fs.writeFileSync(path.join(dashboardDir, 'package.json'), '{"name":"dashboard"}\n')
    expect(startDashboardDevServer(projectDir)).toBeNull()
  })

  it('hasDashboardApp is true with a dashboard app', () => {
    const dashboardDir = path.join(projectDir, 'apps', 'dashboard')
    fs.mkdirSync(dashboardDir, { recursive: true })
    fs.writeFileSync(path.join(dashboardDir, 'package.json'), '{"name":"dashboard"}\n')
    expect(hasDashboardApp(projectDir)).toBe(true)
  })

  // Its own process group gets no hang-up when the terminal closes, so the
  // server listens for it and stops; stop() removes those listeners again.
  it('stops on SIGHUP and SIGTERM until stopped', () => {
    const dashboardDir = path.join(projectDir, 'apps', 'dashboard')
    fs.mkdirSync(path.join(dashboardDir, 'node_modules'), { recursive: true })
    fs.writeFileSync(
      path.join(dashboardDir, 'package.json'),
      '{"name":"dashboard","scripts":{"dev":"node -e \\"setTimeout(() => {}, 60000)\\""}}\n',
    )
    const hup = process.listenerCount('SIGHUP')
    const term = process.listenerCount('SIGTERM')

    const server = startDashboardDevServer(projectDir)
    expect(process.listenerCount('SIGHUP')).toBe(hup + 1)
    expect(process.listenerCount('SIGTERM')).toBe(term + 1)

    server?.stop()
    expect(process.listenerCount('SIGHUP')).toBe(hup)
    expect(process.listenerCount('SIGTERM')).toBe(term)
  })

  // A real SIGTERM stops the whole dev server tree and exits with 143.
  // SIGHUP takes the same handler (checked above), so one signal covers it.
  // Windows has no process groups, so stop() kills only the shell it started
  // there and the process check is POSIX-only.
  it('SIGTERM stops the dev server and exits with 143', async () => {
    const dashboardDir = path.join(projectDir, 'apps', 'dashboard')
    const pidFile = path.join(projectDir, 'dev.pid')
    fs.mkdirSync(path.join(dashboardDir, 'node_modules'), { recursive: true })
    const script = `require('fs').writeFileSync(${JSON.stringify(pidFile)}, String(process.pid)); setTimeout(() => {}, 60000)`
    fs.writeFileSync(
      path.join(dashboardDir, 'package.json'),
      JSON.stringify({
        name: 'dashboard',
        scripts: { dev: `node -e ${JSON.stringify(script)}` },
      }),
    )
    const exit = vi.spyOn(process, 'exit').mockImplementation((() => undefined) as never)
    const server = startDashboardDevServer(projectDir)

    try {
      await vi.waitFor(() => expect(fs.existsSync(pidFile)).toBe(true), { timeout: 10_000 })
      const pid = Number(fs.readFileSync(pidFile, 'utf8'))

      process.emit('SIGTERM', 'SIGTERM')

      expect(exit).toHaveBeenCalledWith(143)
      expect(await server?.url).toBeNull()
      if (process.platform !== 'win32') {
        await vi.waitFor(() => expect(running(pid)).toBe(false), {
          timeout: 10_000,
        })
      }
    } finally {
      server?.stop()
      exit.mockRestore()
    }
  }, 20_000)
})
