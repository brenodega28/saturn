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
const lines = readFileSync(resolve(root, 'fixtures/mobile-v6.jsonl'), 'utf8').split('\n').filter((line) => line.trim())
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

function planApprovalBatch(seq) {
  const changes = [
    row('task', 20, { projectId: 1, title: 'Tidy the footer', body: '', source: 'chat', status: 'running', kind: 'task', parentChatId: 1, leadModel: 'opus', leadEffort: 'medium', createdAt: '2026-11-25 14:40:00.000', updatedAt: '2026-11-25 14:45:00.000' }),
    row('run', 20, {
      projectId: 1, taskId: 20, workflow: 'delivery', currentStep: 'plan', status: 'waitingOnYou', costUSD: 0.4, startedAt: '2026-11-25 14:41:00.000', title: 'Tidy the footer', workflowSnapshot: PLAN_WORKFLOW,
      engineState: JSON.stringify({ hold: { reason: 'plan_approval', stepId: 'plan', runStepId: 200, requestId: 200, message: 'Approve the plan for “Tidy the footer”' } }),
    }),
    row('runStep', 200, { runId: 20, stepId: 'plan', iteration: 1, status: 'waitingOnYou', outcome: 'done', output: JSON.stringify({ plan: PLAN, summary: PLAN.summary }), costUSD: 0.4, startedAt: '2026-11-25 14:41:00.000' }),
    row('leadMessage', 200, { projectId: 1, taskId: 20, kind: 'lead', text: 'Two builders and a review. The plan waits for your OK on each worker’s model.', createdAt: '2026-11-25 14:44:00.000' }),
    row('chatRequest', 200, { projectId: 1, taskId: 20, runId: 20, kind: 'plan_approval', title: 'Approve the plan for “Tidy the footer”', body: PLAN.summary, status: 'open', createdAt: '2026-11-25 14:45:00.000' }),
  ].map((change, index) => ({ ...change, seq: seq + index + 1 }))
  return JSON.stringify({ changes: { _0: { changes, seq: seq + changes.length } } })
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
      for (const line of lines) socket.send(line)
      socket.send(planApprovalBatch(JSON.parse(lines[1]).snapshotBegin._0.seq))
    } else if (message.command) {
      const { id, name, args } = message.command._0
      const answer = name === 'chat.startFixChats'
        ? JSON.parse(Buffer.from(args, 'base64').toString()).fixIDs.map((_, index) => 100 + index)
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
