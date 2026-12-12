// Mocked Machine v6 answers shared by the demo daemon and the tests, shaped like the daemon's machine.* JSON.
const CHECKS = [
  ['connection', 'Connection'], ['claude', 'Claude CLI signed in'], ['git', 'Git identity'], ['worktrees', 'Writable worktree folders'],
  ['disk', 'Free disk space'], ['memory', 'Memory headroom'], ['ports', 'Ports for app previews (3000–3029)'], ['clock', 'Clock in sync'], ['docker', 'Docker'],
]
const RESULTS = {
  connection: 'Daemon reachable', claude: 'Signed in as dev@example.com', git: 'Dev <dev@example.com>', worktrees: 'Writable', disk: '420 GB free',
  memory: '60% used, pressure warning', ports: '30 of 30 free', clock: 'In sync', docker: 'Docker Desktop isn’t running',
}
const WARNINGS = {
  memory: { note: 'Xcode is using 6.1 GB. Quit apps you don’t need.', fix: { id: 'showTopApps', title: 'Show top apps' } },
  docker: { note: 'App previews that need containers won’t start.', fix: { id: 'openDocker', title: 'Open Docker' } },
}

export function demoHistory(now = Date.now()) {
  return Array.from({ length: 120 }, (_, index) => ({
    at: new Date(now - (119 - index) * 30_000).toISOString().replace(/\.\d+Z$/, 'Z'),
    cpu: 30 + 50 * Math.abs(Math.sin(index / 9)), memory: 48 + index * 0.1, disk: 54, netBytesPerSec: 200_000 + 900_000 * Math.abs(Math.sin(index / 5)),
  }))
}

export function demoReport(finished, startedAt = new Date().toISOString().replace(/\.\d+Z$/, 'Z')) {
  const checks = CHECKS.map(([id, name], index) => {
    if (index >= finished) return { id, name, state: index === finished ? 'running' : 'waiting' }
    const warning = WARNINGS[id]
    return { id, name, state: warning ? 'warn' : 'ok', result: RESULTS[id], ...(warning ?? {}) }
  })
  return { state: finished >= CHECKS.length ? 'done' : 'running', startedAt, ...(finished >= CHECKS.length ? { durationMs: 4800 } : {}), checks }
}

export function demoDetail(overrides = {}) {
  return {
    name: 'Studio', kind: 'laptop', status: { level: 'amber', text: 'Online · RAM high' }, connection: { kind: 'local', text: 'This Mac' },
    model: 'MacBook Pro · M3 Max · 36 GB', os: 'macOS 26.1', uptimeSeconds: 3 * 86400 + 4 * 3600, saturnVersion: '2.4.0',
    daemonVersion: '1.0.0 (a1b2c3d)', daemonUpdateAvailable: true,
    health: {
      cpuPercent: 77, load1: 14, load5: 13.2, cores: 10, memoryPercent: 60, memoryPressure: 'warn', diskPercent: 54,
      diskFreeBytes: 420_000_000_000, level: 'amber', problems: ['Memory pressure: warning'], sampledAt: '2026-12-10T12:00:00Z',
    },
    network: { interface: 'en0', inBytesPerSec: 1_200_000, outBytesPerSec: 300_000 },
    memoryTopApp: { name: 'Xcode', bytes: 6_100_000_000 },
    history: demoHistory(),
    projects: [
      { id: 1, name: 'monorepo', path: '~/code/monorepo', branch: 'main', chats: [{ stage: 'building' }, { stage: 'needsYou' }], workers: [{ role: 'builder' }], diskBytes: 4_200_000_000 },
      { id: 2, name: 'mobile-app', path: '~/code/mobile-app', branch: 'release/2.4', chats: [], workers: [], diskBytes: 1_300_000_000 },
    ],
    agents: [
      { id: 11, name: 'Front-end Dev', role: 'builder', project: 'monorepo', activity: 'Editing src/MobileMenu.tsx', cpuPercent: 12, memoryBytes: 410_000_000, startedAt: new Date(Date.now() - 14 * 60_000).toISOString() },
      { id: 12, name: 'Reviewer', role: 'checker', project: 'monorepo', activity: 'Checking screenshots', cpuPercent: 4, memoryBytes: 220_000_000, startedAt: new Date(Date.now() - 5 * 60_000).toISOString() },
    ],
    tools: [
      { name: 'Claude CLI', version: '2.1.4', state: 'ok' }, { name: 'git', version: '2.47.0', state: 'ok' }, { name: 'Node', version: '22.11.0', state: 'ok' },
      { name: 'Python', version: '3.13.1', state: 'ok' }, { name: 'uv', version: '0.5.2', state: 'ok' }, { name: 'pnpm', state: 'missing' }, { name: 'Docker', version: '27.3.1', state: 'notRunning' },
    ],
    diagnostics: { ...demoReport(9, new Date(Date.now() - 2 * 86400_000).toISOString()), checks: demoReport(9).checks.map((check) => ({ ...check, state: 'ok', note: undefined, fix: undefined })) },
    ...overrides,
  }
}

export const DEMO_TOP_APPS = [{ name: 'Xcode', bytes: 6_100_000_000 }, { name: 'Chrome', bytes: 3_400_000_000 }, { name: 'Slack', bytes: 1_200_000_000 }]
export const DEMO_REPORT_TEXT = 'Machine report: Studio\nMemory headroom: warning\nDocker: warning\n'
export const DEMO_CHECK_COUNT = CHECKS.length
