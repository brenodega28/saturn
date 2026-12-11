#!/usr/bin/env node
// A stand-in daemon for trying the client without saturnd: replays fixtures/mobile-v6.jsonl over /ws
// and accepts the pairing code 123456 on POST /pair.
// Usage: node scripts/demo-daemon.mjs [--port 7979], then SATURN_REMOTE_URL=http://127.0.0.1:7979 npm run dev
import { readFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { WebSocketServer } from 'ws'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const portIndex = process.argv.indexOf('--port')
const port = Number(portIndex >= 0 ? process.argv[portIndex + 1] : 7979)
const SPEND = { weekUSD: 257.4, monthUSD: 642.1 }
const PLAN_LIMITS = {
  claude: { session: { utilization: 27, resetsAt: '2026-12-10T22:00:00Z' }, week: { utilization: 41, resetsAt: '2026-12-14T01:00:00Z' }, needsSignIn: false },
  antigravity: {
    quotas: [
      { group: 'Gemini Models', window: 'weekly', remaining: 74, resetsAt: '2026-12-17T19:40:07Z' },
      { group: 'Gemini Models', window: 'fiveHour', remaining: 1, resetsAt: '2026-12-11T00:40:07Z' },
      { group: 'Claude and GPT models', window: 'weekly', remaining: 100 },
      { group: 'Claude and GPT models', window: 'fiveHour', remaining: 100 },
    ],
    needsSignIn: false,
    notInstalled: false,
  },
  updatedAt: '2026-12-10T12:00:00Z',
}
function withLimits(line) {
  const message = JSON.parse(line)
  if (!message.live) return line
  return JSON.stringify({ live: { _0: { ...message.live._0, spend: SPEND, planLimits: PLAN_LIMITS } } })
}
const lines = readFileSync(resolve(root, 'fixtures/mobile-v6.jsonl'), 'utf8').split('\n').filter((line) => line.trim()).map(withLimits)
const TOKEN = 'demo-token'
const DIFF = { paths: ['src/Hamburger.tsx', 'src/MobileMenu.tsx', 'src/nav.module.css', 'src/nav.spec.ts', 'src/App.tsx', 'src/index.css', 'e2e/menu.spec.ts'], added: 186, deleted: 24 }
const RATING = JSON.parse(readFileSync(resolve(root, 'fixtures/repo-rating.json'), 'utf8'))
const RATING_DETAIL = { ...RATING.payload, report: RATING.report, fixes: RATING.payload.fixes.map((fix) => ({ ...fix, prompt: RATING.prompts[fix.id] })) }
const tool = (id, name, target, actionKeys, isError = false) => ({ id, name, target, isError, isFinished: true, actionKeys })
const ACTIVITY = [
  { id: 'activity-3-2', agentId: 3, agentName: 'Lead', role: 'lead', startedAt: '2026-11-25T13:44:10Z', updatedAt: '2026-11-25T13:44:40Z', isRunning: false, failureCount: 0,
    actions: [{ kind: 'read', key: 'read', label: 'Read 2 files', count: 2, files: ['AGENTS.md', 'src/App.tsx'] }, { kind: 'searched', key: 'searched', label: 'Searched once', count: 1 }],
    tools: [tool('l1', 'Read', 'AGENTS.md', ['read']), tool('l2', 'Read', 'src/App.tsx', ['read']), tool('l3', 'Grep', 'Navigation', ['searched'])] },
  { id: 'activity-11-2', agentId: 11, agentName: 'Front-end Dev', role: 'builder', startedAt: '2026-11-25T13:45:20Z', updatedAt: '2026-11-25T14:02:50Z', isRunning: false, failureCount: 1,
    actions: [
      { kind: 'edited', key: 'edited', label: 'Edited 4 files', count: 4, files: ['src/Hamburger.tsx', 'src/MobileMenu.tsx', 'src/nav.module.css', 'src/App.tsx'] },
      { kind: 'ranTests', key: 'ranTests', label: 'Ran tests', count: 1 }, { kind: 'builtApp', key: 'builtApp', label: 'Built the app', count: 1 },
    ],
    tools: [
      tool('d1', 'Write', 'src/Hamburger.tsx', ['edited']), tool('d2', 'Write', 'src/MobileMenu.tsx', ['edited']), tool('d3', 'Edit', 'src/nav.module.css', ['edited']),
      tool('d4', 'Edit', 'src/App.tsx', ['edited']), tool('d5', 'Bash', 'npm test -- nav', ['ranTests'], true), tool('d6', 'Bash', 'npm test', ['ranTests']),
      tool('d7', 'Bash', 'npm run build', ['builtApp']),
    ] },
  { id: 'activity-12-2', agentId: 12, agentName: 'Reviewer', role: 'checker', startedAt: '2026-11-25T14:05:30Z', updatedAt: '2026-11-25T14:21:00Z', isRunning: true, failureCount: 0,
    actions: [
      { kind: 'ranE2ETests', key: 'ranE2ETests', label: 'Ran e2e tests', count: 1 }, { kind: 'tookScreenshots', key: 'tookScreenshots', label: 'Took screenshots', count: 0 },
      { kind: 'checkedScreenshots', key: 'checkedScreenshots', label: 'Checked 3 screenshots', count: 3 }, { kind: 'read', key: 'read', label: 'Read 1 file', count: 1, files: ['src/MobileMenu.tsx'] },
    ],
    tools: [
      tool('r1', 'Bash', 'npm run screenshots', ['ranE2ETests', 'tookScreenshots']), tool('r2', 'Read', 'screenshots/menu-open.png', ['checkedScreenshots']),
      tool('r3', 'Read', 'screenshots/menu-closed.png', ['checkedScreenshots']), tool('r4', 'Read', 'screenshots/menu-dark.png', ['checkedScreenshots']),
      tool('r5', 'Read', 'src/MobileMenu.tsx', ['read']),
    ] },
]
const ANSWERS = { 'run.diffSummary': DIFF, 'chat.approveSpec': 1, 'run.push': 'Pushed.', 'chat.repoRating': RATING_DETAIL }

const server = createServer((request, response) => {
  if (request.method === 'POST' && request.url === '/pair') {
    let body = ''
    request.on('data', (chunk) => { body += chunk })
    request.on('end', () => {
      const { code } = JSON.parse(body || '{}')
      response.writeHead(code === '123456' ? 200 : 401, { 'Content-Type': 'application/json' })
      response.end(code === '123456' ? JSON.stringify({ token: TOKEN, deviceID: '00000000-0000-4000-8000-000000000001' }) : '{}')
    })
    return
  }
  response.writeHead(404)
  response.end()
})

const sockets = new WebSocketServer({ server, path: '/ws' })
sockets.on('connection', (socket, request) => {
  if (new URL(request.url ?? '', 'http://localhost').searchParams.get('token') !== TOKEN) {
    socket.close(4401, 'unauthorized')
    return
  }
  socket.on('message', (data) => {
    const message = JSON.parse(data.toString())
    if (message.hello) {
      for (const line of lines) socket.send(line)
    } else if (message.command) {
      const { id, name, args } = message.command._0
      const parsed = JSON.parse(Buffer.from(args, 'base64').toString())
      const answer = name === 'chat.startFixChats' ? parsed.fixIDs.map((_, index) => 100 + index)
        : name === 'chat.activity' ? (parsed.chatID === 3 ? ACTIVITY : [])
          : ANSWERS[name] ?? {}
      const ok = Buffer.from(JSON.stringify(answer)).toString('base64')
      socket.send(JSON.stringify({ result: { _0: { id, ok } } }))
    } else if (message.file) {
      const { requestID } = message.file._0
      const text = Buffer.from('## Summary\nCheck that one e2e test covers sign-up to checkout.\n').toString('base64')
      socket.send(JSON.stringify({ fileChunk: { _0: { requestID, offset: 0, data: text, end: true, caughtUp: false } } }))
    }
  })
})

server.listen(port, '127.0.0.1', () => console.log(`Demo daemon on http://127.0.0.1:${port} (pairing code 123456)`))
