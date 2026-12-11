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
const PLAN = {
  summary: 'Split the footer work: data in the engine, the card in the app.',
  tasks: [
    { id: 'engine', title: 'Footer links in the engine', agent: 'builder', skills: [], files: ['Sources/Footer.swift'], model: 'opus', model_reason: 'Changes the daemon protocol' },
    { id: 'card', title: 'Footer card', agent: 'builder', skills: [], files: ['web/src/Footer.tsx'], model: 'sonnet', model_reason: 'UI tweak in two files' },
  ],
  checkers: [{ step: 'review', model: 'sonnet', model_reason: 'Reads a small diff' }],
}
const PLAN_WORKFLOW = 'name: Delivery\nsteps:\n  - id: plan\n    type: agent\n    agent: lead\n  - id: build\n    type: spawn\n    agent: builder\n  - id: review\n    type: agent\n    agent: checker\n'

function row(table, id, values) {
  const encoded = {}
  for (const [key, value] of Object.entries({ id, ...values })) {
    encoded[key] = value === null ? null : typeof value === 'number' ? (Number.isInteger(value) ? { i: value } : { r: value }) : { t: String(value) }
  }
  return { table, op: 'upsert', rowID: id, row: encoded }
}

function demoBatch(seq) {
  const changes = [
    row('task', 20, { projectId: 1, title: 'Tidy the footer', body: '', source: 'chat', status: 'running', kind: 'task', parentChatId: 1, leadModel: 'opus', leadEffort: 'medium', createdAt: '2026-11-25 14:40:00.000', updatedAt: '2026-11-25 14:45:00.000' }),
    row('run', 20, {
      projectId: 1, taskId: 20, workflow: 'delivery', currentStep: 'plan', status: 'waitingOnYou', costUSD: 0.4, startedAt: '2026-11-25 14:41:00.000', title: 'Tidy the footer', workflowSnapshot: PLAN_WORKFLOW,
      engineState: JSON.stringify({ hold: { reason: 'plan_approval', stepId: 'plan', runStepId: 200, requestId: 200, message: 'Approve the plan for “Tidy the footer”' } }),
    }),
    row('runStep', 200, { runId: 20, stepId: 'plan', iteration: 1, status: 'waitingOnYou', outcome: 'done', output: JSON.stringify({ plan: PLAN, summary: PLAN.summary }), costUSD: 0.4, startedAt: '2026-11-25 14:41:00.000' }),
    row('leadMessage', 200, { projectId: 1, taskId: 20, kind: 'lead', text: 'Two builders and a review. The plan waits for your OK on each worker’s model.', createdAt: '2026-11-25 14:44:00.000' }),
    row('chatRequest', 200, { projectId: 1, taskId: 20, runId: 20, kind: 'plan_approval', title: 'Approve the plan for “Tidy the footer”', body: PLAN.summary, status: 'open', createdAt: '2026-11-25 14:45:00.000' }),
    ...mergeApprovalRows(),
  ].map((change, index) => ({ ...change, seq: seq + index + 1 }))
  return JSON.stringify({ changes: { _0: { changes, seq: seq + changes.length } } })
}

function mergeApprovalRows() {
  return [
    row('runStep', 33, { runId: 3, stepId: 'approve', iteration: 1, status: 'waitingOnYou', costUSD: 0, startedAt: '2026-11-25 14:22:00.000' }),
    row('chatMessage', 300, {
      projectId: 1, taskId: 10, kind: 'note', text: 'Task “Hamburger menu for mobile” is ready to merge — saturn://chat/3', title: 'task-report:3:ready-to-merge:3:33', createdAt: '2026-11-25 14:22:01.000',
    }),
  ]
}

const tool = (id, name, target, actionKeys, isError = false) => ({ id, name, target, isError, isFinished: true, actionKeys })
const ACTIVITY = [
  { id: 'activity-3-2', agentId: 3, agentName: 'Pilot 3', role: 'pilot', startedAt: '2026-11-25T13:44:10Z', updatedAt: '2026-11-25T13:44:40Z', isRunning: false, failureCount: 0,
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
const HOST_HEALTH = {
  cpuPercent: 77, load1: 14, load5: 13.2, cores: 10, memoryPercent: 60, memoryPressure: 'warn',
  diskPercent: 54, diskFreeBytes: 420_000_000_000, level: 'amber', problems: ['Memory pressure: warning', 'Load 14 on 10 cores'],
}
function withHostHealth(line) {
  const message = JSON.parse(line)
  if (!message.live) return line
  message.live._0.hostHealth = { ...HOST_HEALTH, sampledAt: new Date().toISOString().replace(/\.\d+Z$/, 'Z') }
  return JSON.stringify(message)
}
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
      for (const line of lines) socket.send(withHostHealth(line))
      socket.send(demoBatch(JSON.parse(lines[1]).snapshotBegin._0.seq))
    } else if (message.command) {
      const { id, name, args } = message.command._0
      const parsed = JSON.parse(Buffer.from(args, 'base64').toString())
      if (name === 'approval.answerQuestion') return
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
