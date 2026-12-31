#!/usr/bin/env node
// A stand-in daemon for trying the client without saturnd: replays fixtures/mobile-v6.jsonl over /ws,
// serves a second fleet machine on /ws/fleet/<id> and accepts the pairing code 123456 on POST /pair.
// Usage: node scripts/demo-daemon.mjs [--port 7979], then SATURN_REMOTE_URL=http://127.0.0.1:7979 npm run dev
import { readFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { WebSocketServer } from 'ws'
import { DEMO_CHECK_COUNT, DEMO_REPORT_TEXT, DEMO_TOP_APPS, demoDetail, demoReport } from './machine-demo.mjs'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const portIndex = process.argv.indexOf('--port')
const portArg = portIndex >= 0 ? process.argv[portIndex + 1] : '7979'
const port = Number(portArg)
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
const PLAN_ALERTS = [
  { id: 'claude-session-25-1797026400', provider: 'claude', window: 'session', threshold: 25, utilization: 27, resetsAt: '2026-12-10T22:00:00Z', at: '2026-12-10T19:12:00Z' },
  { id: 'antigravity-session-75-1797036000', provider: 'antigravity', window: 'session', threshold: 75, utilization: 99, resetsAt: '2026-12-11T00:40:00Z', at: '2026-12-10T19:30:00Z' },
]
const MERGE_QUEUE = [
  { id: 4, projectId: 1, taskId: 61, runId: 61, title: 'Fix the login redirect', state: 'conflict', position: 1, conflictFiles: ['src/auth/redirect.ts', 'src/App.tsx'] },
  { id: 1, projectId: 2, taskId: 4, runId: 4, title: 'Check the deploy script on the build box', state: 'resolving', position: 1, conflictFiles: ['deploy.sh'] },
  { id: 2, projectId: 3, taskId: 9, runId: 9, title: 'Add a CHANGELOG entry for 2.4', state: 'queued', position: 1, conflictFiles: [] },
]
const MERGE_QUEUE_CHATS = { 2: 6 }
const RUNNING_CHECKER = [28, { canResume: true, isUpdatingMemory: false, setupFailed: false, isQueued: false, isSettingUp: false, isRunning: true, isStopping: false, queuedMessages: [], lastOutputAt: '2026-11-25T14:31:00Z' }]
function withLimits(line) {
  const message = JSON.parse(line)
  if (!message.live) return line
  const live = message.live._0
  const agents = [...(live.agents ?? []), ...RUNNING_CHECKER]
  return JSON.stringify({ live: { _0: { ...live, agents, spend: SPEND, planLimits: PLAN_LIMITS, planAlerts: PLAN_ALERTS, mergeQueue: MERGE_QUEUE } } })
}
const lines = readFileSync(resolve(root, 'fixtures/mobile-v6.jsonl'), 'utf8').split('\n').filter((line) => line.trim()).map(withLimits)
const TOKEN = 'demo-token'
const DIFF_FILES = [
  { path: 'src/Hamburger.tsx', added: 48, deleted: 0 },
  { path: 'src/MobileMenu.tsx', added: 72, deleted: 6 },
  { path: 'src/nav.module.css', added: 22, deleted: 4 },
  { path: 'src/nav.spec.ts', added: 18, deleted: 0 },
  { path: 'src/App.tsx', added: 6, deleted: 11 },
  { path: 'src/index.css', added: 2, deleted: 3 },
  { path: 'e2e/menu.spec.ts', added: 18, deleted: 0 },
]
const DIFF = { paths: DIFF_FILES.map((file) => file.path), files: DIFF_FILES, added: 186, deleted: 24 }
const RATING = JSON.parse(readFileSync(resolve(root, 'fixtures/repo-rating.json'), 'utf8'))
const RATING_DETAIL = { ...RATING.payload, report: RATING.report, fixes: RATING.payload.fixes.map((fix) => ({ ...fix, prompt: RATING.prompts[fix.id] })) }
const SPEC_WORKERS = [
  { role: 'builder', name: 'Engine Dev', reason: 'Footer links in the daemon', model: 'opus', model_reason: 'Changes the daemon protocol', leadRole: 'builder', leadModel: 'opus' },
  { role: 'builder', name: 'Front-end Dev', reason: 'The footer card', model: 'sonnet', model_reason: 'UI tweak in two files', leadRole: 'builder', leadModel: 'haiku' },
  { role: 'code-reviewer', name: 'Reviewer', reason: 'Reviews both branches', model: 'sonnet', model_reason: 'Reads a small diff', leadRole: 'code-reviewer', leadModel: 'sonnet' },
  { role: 'qa-tester', name: 'QA', reason: 'Tests the footer end to end', model: 'opus', model_reason: 'Runs the full app flow', leadRole: 'qa-tester', leadModel: 'opus' },
]
const SPEC_TEXT = JSON.stringify({ version: 1, criteria: 2, brief: 'Footer links come from the engine; the app shows them in a card.', criteriaText: ['The footer lists every link', 'The card fits a phone'], workers: SPEC_WORKERS })
const GATE_FINDINGS = JSON.stringify({ gates: { findings: [
  { kind: 'size', severity: 'blocking', title: 'The change is larger than the limit', detail: 'Split it, or accept the size.', agentName: 'Builder 2', value: 612, limit: 400, files: [{ path: 'Sources/Engine/Router.swift', note: '+280' }, { path: 'Sources/Engine/Planner.swift', note: '+190' }, { path: '+4 more files' }] },
  { kind: 'duplication', severity: 'warning', title: 'Duplicated block', detail: 'The same 24 lines appear twice.', agentName: 'Builder 2', value: 24, limit: 15, files: [{ path: 'web/src/nav.tsx', note: ':88' }] },
  { kind: 'complexity', severity: 'warning', title: 'Complex function', detail: 'Too many branches.', agentName: 'Builder 3', value: 14, limit: 10, files: [{ path: 'web/src/menu.tsx', note: ':41' }] },
] } })

function row(table, id, values) {
  const encoded = {}
  for (const [key, value] of Object.entries({ id, ...values })) {
    encoded[key] = value === null ? null : typeof value === 'number' ? (Number.isInteger(value) ? { i: value } : { r: value }) : { t: String(value) }
  }
  return { table, op: 'upsert', rowID: id, row: encoded }
}

const SHOT_PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64')
const CRITERIA = [
  { criterion: 'The hamburger menu opens on tap', status: 'pass', evidence: 'nav.spec.ts › opens the menu on tap passed in 0.4s.' },
  { criterion: 'The menu closes on outside tap', status: 'pass', evidence: 'e2e/menu.spec.ts covers the outside tap.' },
  { criterion: 'The menu is reachable by keyboard', status: 'fail', evidence: 'Focus never leaves the page while the menu is open.' },
  { criterion: 'Looks right at 390px wide', status: 'notVerified' },
  { criterion: 'Works in dark mode', status: 'pending' },
]
const ORIGIN_STATUS = {
  branch: 'main', upstream: 'origin/main', ahead: 2, behind: 0, checkedAt: '2026-11-25T14:30:00Z',
  recent: [
    { sha: '9f3c2ab41d', subject: 'Merge hamburger menu', date: '2026-11-25T14:20:00Z' },
    { sha: '4be1d7c09a', subject: 'Add the nav tests', date: '2026-11-25T13:10:00Z' },
    { sha: 'a01f55e3b2', subject: 'Release 3.1', date: '2026-11-24T17:00:00Z' },
  ],
}

function reviewRows() {
  return [
    row('pin', 1, { runId: 3, file: 'src/MobileMenu.tsx', startLine: 42, title: 'Menu trap focus is never released', status: 'open', category: 'correctness' }),
    row('evidence', 1, { runId: 3, kind: 'screenshot', title: 'Menu closed' }),
    row('evidence', 2, { runId: 3, kind: 'screenshot', title: 'Menu open' }),
  ]
}

function demoBatch(seq) {
  const changes = [
    row('task', 3, { projectId: 1, title: 'Hamburger menu for mobile', body: '', source: 'chat', status: 'waitingOnYou', kind: 'task', chatModel: 'opus', chatEffort: 'medium', machineDaemonId: FLEET_ID, createdAt: '2026-11-25 13:43:00.000', updatedAt: '2026-11-25 14:22:00.000', viewedAt: '2026-11-25 14:22:00.000' }),
    row('task', 1, {
      projectId: 1, title: 'Rate-limit the public API before the launch', body: '', source: 'chat', status: 'waitingOnYou', kind: 'task',
      chatModel: 'opus', chatEffort: 'high', createdAt: '2026-11-25 13:30:00.000', updatedAt: '2026-11-25 13:40:00.000', viewedAt: '2026-11-25 13:31:00.000',
    }),
    row('task', 20, { projectId: 1, title: 'Tidy the footer', body: '', source: 'chat', status: 'incoming', kind: 'task', parentChatId: 1, chatModel: 'opus', createdAt: '2026-11-25 14:40:00.000', updatedAt: '2026-11-25 14:45:00.000' }),
    row('chatMessage', 200, { projectId: 1, taskId: 20, kind: 'user', text: 'Tidy the footer: links from the engine and a card in the app', createdAt: '2026-11-25 14:40:00.000' }),
    row('chatMessage', 201, { projectId: 1, taskId: 20, kind: 'specDraft', title: 'Tidy the footer', status: 'open', createdAt: '2026-11-25 14:44:00.000', text: SPEC_TEXT }),
    row('task', 22, { projectId: 1, title: 'Ship the settings page', body: '', source: 'chat', status: 'running', kind: 'task', chatModel: 'opus', createdAt: '2026-11-25 14:30:00.000', updatedAt: '2026-11-25 14:45:00.000' }),
    row('chatMessage', 220, { projectId: 1, taskId: 22, kind: 'specDraft', title: 'Ship the settings page', status: 'started', createdAt: '2026-11-25 14:31:00.000', text: SPEC_TEXT }),
    row('task', 23, { projectId: 1, title: 'Rewrite the sync engine', body: '', source: 'chat', status: 'running', kind: 'task', chatModel: 'opus', createdAt: '2026-11-25 14:20:00.000', updatedAt: '2026-11-25 14:46:00.000', stoppedAt: '2026-11-25T14:12:00Z' }),
    row('chatMessage', 230, { projectId: 1, taskId: 23, kind: 'specDraft', title: 'Rewrite the sync engine', status: 'open', createdAt: '2026-11-25 14:21:00.000', text: SPEC_TEXT }),
    ...roadmapRows(),
    ...reviewRows(),
    ...mergeApprovalRows(),
    ...gateRows(),
    ...planLimitRows(),
    ...runningTaskRows(),
    ...clearedChatRows(),
  ].map((change, index) => ({ ...change, seq: seq + index + 1 }))
  return JSON.stringify({ changes: { _0: { changes, seq: seq + changes.length } } })
}

const CLEARED = [
  { id: 210, kind: 'user', text: 'Which services still call the v1 auth endpoint?', createdAt: '2026-11-25 10:02:00.000', clearedAt: '2026-11-25 11:00:00.000' },
  { id: 211, kind: 'agent', text: 'Billing and the admin panel. I opened a task to move both to v2.', createdAt: '2026-11-25 10:04:00.000', clearedAt: '2026-11-25 11:00:00.000' },
  { id: 212, kind: 'note', text: 'Chat cleared', createdAt: '2026-11-25 11:00:00.000', clearedAt: '2026-11-25 14:10:00.000' },
  { id: 213, kind: 'user', text: 'Draft the release notes for 3.1', createdAt: '2026-11-25 13:20:00.000', clearedAt: '2026-11-25 14:10:00.000' },
  { id: 214, kind: 'agent', text: 'Here is a first pass with the three headline changes and the migration note.', createdAt: '2026-11-25 13:22:00.000', clearedAt: '2026-11-25 14:10:00.000' },
]

const iso = (value) => value.replace(' ', 'T').replace(/\.\d+$/, 'Z')

const CLEARED_HISTORY = {
  sections: ['2026-11-25 14:10:00.000', '2026-11-25 11:00:00.000'].map((clearedAt) => ({
    clearedAt: iso(clearedAt),
    messages: CLEARED.filter((message) => message.clearedAt === clearedAt)
      .map((message) => ({ ...message, projectId: 4, taskId: 21, createdAt: iso(message.createdAt), clearedAt: iso(message.clearedAt) })),
  })),
}

function clearedChatRows() {
  return [
    row('task', 21, { projectId: 4, title: 'Commander', body: '', source: 'chat', status: 'incoming', kind: 'chat', chatModel: 'opus', createdAt: '2026-11-25 10:00:00.000', updatedAt: '2026-11-25 14:10:00.000', lastClearedAt: '2026-11-25 14:10:00.000' }),
    ...CLEARED.map(({ id, ...message }) => row('chatMessage', id, { projectId: 4, taskId: 21, ...message })),
    row('chatMessage', 215, { projectId: 4, taskId: 21, kind: 'note', text: 'Chat cleared', createdAt: '2026-11-25 14:10:00.000' }),
  ]
}

function mergeApprovalRows() {
  return [
    row('runStep', 33, { runId: 3, stepId: 'approve', iteration: 1, status: 'waitingOnYou', costUSD: 0, startedAt: '2026-11-25 14:22:00.000' }),
    row('chatMessage', 300, {
      projectId: 1, taskId: 11, kind: 'note', text: 'Task “Hamburger menu for mobile” is ready to merge — saturn://chat/3', title: 'task-report:3:ready-to-merge:3:33', createdAt: '2026-11-25 14:22:01.000',
    }),
  ]
}

function gateRows() {
  const runRow = (id, taskId, title, status, engineState) => row('run', id, {
    projectId: 1, taskId, workflow: 'delivery', currentStep: 'gates', status, startedAt: '2026-11-25 14:00:00.000', title,
    workflowSnapshot: '', engineState, baseBranch: 'main', costUSD: 0,
  })
  const gateStep = (id, runId, status, outcome, output) => row('runStep', id, { runId, stepId: 'gates', iteration: 1, status, outcome, output, costUSD: 0, startedAt: '2026-11-25 14:10:00.000' })
  const note = (id, taskId, runId, stepId, title, at) => row('chatMessage', id, {
    projectId: 1, taskId: 11, kind: 'note', text: `Task “${title}” needs your decision on gate findings — saturn://chat/${taskId}`,
    title: `task-report:${taskId}:gate-decision:${runId}:${stepId}`, createdAt: at,
  })
  const hold = JSON.stringify({ hold: { reason: 'gates', stepId: 'gates', runStepId: 81, requestId: 82, message: 'Gates found blocking issues', handledBy: 'user' } })
  return [
    row('task', 60, { projectId: 1, title: 'Add the nav tests', body: '', source: 'chat', status: 'running', kind: 'task', parentChatId: 11, createdAt: '2026-11-25 13:50:00.000', updatedAt: '2026-11-25 14:12:00.000' }),
    runRow(60, 60, 'Add the nav tests', 'waitingOnYou', hold),
    gateStep(81, 60, 'waitingOnYou', null, GATE_FINDINGS),
    row('chatRequest', 82, { projectId: 1, taskId: 60, runId: 60, kind: 'gate', title: 'Gate findings', body: '2 blocking findings\n• Unused import in nav.tsx\n• Missing aria-label on the menu button', status: 'open', createdAt: '2026-11-25 14:12:00.000' }),
    note(310, 60, 60, 81, 'Add the nav tests', '2026-11-25 14:12:01.000'),
    row('task', 65, { projectId: 1, title: 'Wire the billing hooks', body: '', source: 'chat', status: 'running', kind: 'task', createdAt: '2026-11-25 13:30:00.000', updatedAt: '2026-11-25 14:15:00.000' }),
    runRow(65, 65, 'Wire the billing hooks', 'running', '{}'),
    gateStep(86, 65, 'succeeded', 'passed', GATE_FINDINGS),
    row('chatMessage', 321, { projectId: 1, taskId: 65, kind: 'user', text: 'Wire the billing hooks', createdAt: '2026-11-25 13:30:00.000' }),
    row('chatMessage', 322, { projectId: 1, taskId: 63, kind: 'user', text: 'Migrate the schema', createdAt: '2026-11-25 13:20:00.000' }),
    row('chatRequest', 87, { projectId: 1, taskId: 65, runId: 65, kind: 'gate', title: 'Gate findings', body: '3 findings need a look.', status: 'answered', createdAt: '2026-11-25 14:12:00.000', resolvedAt: '2026-11-25 14:14:00.000' }),
    row('task', 63, { projectId: 1, title: 'Migrate the schema', body: '', source: 'chat', status: 'running', kind: 'task', parentChatId: 11, createdAt: '2026-11-25 13:20:00.000', updatedAt: '2026-11-25 14:16:00.000', stoppedAt: '2026-11-25T14:12:00Z' }),
    runRow(63, 63, 'Migrate the schema', 'waitingOnYou', hold),
    gateStep(88, 63, 'waitingOnYou', null, GATE_FINDINGS),
    row('chatRequest', 89, { projectId: 1, taskId: 63, runId: 63, kind: 'gate', title: 'Gate findings', body: '3 findings need a look.', status: 'open', createdAt: '2026-11-25 14:12:00.000' }),
    row('task', 61, { projectId: 1, title: 'Fix the login redirect', body: '', source: 'chat', status: 'running', kind: 'task', parentChatId: 11, createdAt: '2026-11-25 13:40:00.000', updatedAt: '2026-11-25 14:05:00.000' }),
    runRow(61, 61, 'Fix the login redirect', 'running', '{}'),
    gateStep(83, 61, 'succeeded', 'passed'),
    note(311, 61, 61, 83, 'Fix the login redirect', '2026-11-25 14:05:01.000'),
    row('chatRequest', 94, { projectId: 1, taskId: 61, kind: 'notice', title: 'This chat has passed $10', body: '', status: 'open', createdAt: '2026-11-25 14:05:30.000' }),
    row('chatRequest', 84, { projectId: 1, taskId: 61, runId: 61, kind: 'question', title: 'Which redirect target?', body: '', status: 'open', createdAt: '2026-11-25 14:06:00.000',
      questions: JSON.stringify([{ question: 'Where should the login redirect go after sign-in?', options: ['The dashboard', 'The last page'] }]) }),
    row('chatMessage', 312, { projectId: 1, taskId: 61, kind: 'permission', text: 'Run npm test -- login', permissionRequestId: 85, permissionStatus: 'pending', capability: 'shell', createdAt: '2026-11-25 14:07:00.000' }),
  ]
}

function planLimitRows() {
  const planLimit = { provider: 'claude', window: 'week', utilization: 0.91, resetsAt: '2026-12-14T09:00:00Z' }
  const hold = JSON.stringify({ hold: { reason: 'plan_limit', stepId: 'build', runStepId: 91, requestId: 92, message: 'Paused: Claude weekly limit at 91%', planLimit, handledBy: 'user' } })
  const agent = (id, model, name) => row('agent', id, { projectId: 1, runId: 62, role: 'builder', name, status: 'idle', model, createdAt: '2026-11-25 14:00:00.000', updatedAt: '2026-11-25 14:20:00.000' })
  return [
    row('task', 62, { projectId: 1, title: 'Migrate the settings screen', body: '', source: 'chat', status: 'running', kind: 'task', parentChatId: 11, createdAt: '2026-11-25 13:55:00.000', updatedAt: '2026-11-25 14:20:00.000' }),
    row('run', 62, { projectId: 1, taskId: 62, workflow: 'delivery', currentStep: 'build', status: 'waitingOnYou', startedAt: '2026-11-25 14:00:00.000', title: 'Migrate the settings screen', workflowSnapshot: '', engineState: hold, baseBranch: 'main', costUSD: 0 }),
    row('runStep', 91, { runId: 62, stepId: 'build', iteration: 1, status: 'waitingOnYou', costUSD: 0, startedAt: '2026-11-25 14:10:00.000' }),
    row('chatRequest', 92, { projectId: 1, taskId: 62, runId: 62, kind: 'plan_limit', title: 'Plan limit reached', body: 'The crew paused before the next step.', status: 'open', createdAt: '2026-11-25 14:20:00.000' }),
    agent(62, 'sonnet', 'Settings Dev'),
    agent(63, 'agy:gemini-3-pro', 'Antigravity Dev'),
  ]
}

function roadmapRows() {
  const tasks = [
    { key: 'api', title: 'Add the usage API', brief: 'Endpoints that return per-project usage.', dependsOn: [], workers: [SPEC_WORKERS[0]], taskId: 70, status: 'done', stage: 'finished' },
    { key: 'screen', title: 'Build the usage screen', brief: 'Renders the usage API on the phone.', dependsOn: ['api'], workers: [SPEC_WORKERS[0]], taskId: 71, status: 'incoming', stage: 'waiting' },
    { key: 'docs', title: 'Document usage limits', brief: 'Describe the limits in the docs.', dependsOn: [], workers: [SPEC_WORKERS[0]], taskId: 72, status: 'running', stage: 'building' },
  ]
  return [
    row('task', 69, { projectId: 1, title: 'Usage roadmap', body: '', source: 'chat', status: 'running', kind: 'task', isMajorTask: 1, parentChatId: 1, createdAt: '2026-11-25 14:45:00.000', updatedAt: '2026-11-25 14:46:00.000' }),
    row('chatMessage', 690, { projectId: 1, taskId: 69, kind: 'note', text: 'Major task for the usage roadmap.', createdAt: '2026-11-25 14:45:00.000' }),
    row('run', 70, { projectId: 1, taskId: 70, workflow: 'delivery', status: 'succeeded', startedAt: '2026-11-25 14:46:00.000', endedAt: '2026-11-25 14:50:00.000', title: 'Add the usage API', workflowSnapshot: '', engineState: '{}', baseBranch: 'main', costUSD: 0.8 }),
    row('task', 72, { projectId: 1, title: 'Document usage limits', body: '', source: 'chat', status: 'running', kind: 'task', majorTaskId: 69, parentChatId: 1, createdAt: '2026-11-25 14:46:00.000', updatedAt: '2026-11-25 14:51:00.000' }),
    row('chatMessage', 720, { projectId: 1, taskId: 72, kind: 'note', text: 'Created from the roadmap.', createdAt: '2026-11-25 14:46:00.000' }),
    row('run', 72, { projectId: 1, taskId: 72, workflow: 'delivery', currentStep: 'build', status: 'running', startedAt: '2026-11-25 14:51:00.000', title: 'Document usage limits', workflowSnapshot: '', engineState: '{}', baseBranch: 'main', costUSD: 0.2 }),
    row('task', 70, { projectId: 1, title: 'Add the usage API', body: '', source: 'chat', status: 'incoming', kind: 'task', majorTaskId: 69, parentChatId: 1, createdAt: '2026-11-25 14:46:00.000', updatedAt: '2026-11-25 14:46:00.000' }),
    row('chatMessage', 700, { projectId: 1, taskId: 70, kind: 'note', text: 'Created from the roadmap.', createdAt: '2026-11-25 14:46:00.000' }),
    row('task', 71, {
      projectId: 1, title: 'Build the usage screen', body: '', source: 'chat', status: 'incoming', kind: 'task', parentChatId: 1,
      dependsOnTaskIds: '[70]', majorTaskId: 69, createdAt: '2026-11-25 14:46:00.000', updatedAt: '2026-11-25 14:46:00.000',
    }),
    row('chatMessage', 710, { projectId: 1, taskId: 71, kind: 'note', text: 'Created from the roadmap. It starts when Add the usage API merges.', createdAt: '2026-11-25 14:46:00.000' }),
    row('chatMessage', 202, {
      projectId: 1, taskId: 20, kind: 'specDraft', title: 'Usage roadmap', status: 'open', createdAt: '2026-11-25 14:45:00.000',
      text: JSON.stringify({ version: 1, criteria: 3, brief: 'Three tasks: the API, the screen on top of it, and the docs.', draftId: 'roadmap', majorTaskId: 69, tasks }),
    }),
  ]
}

function runningTaskRows() {
  return [
    row('task', 64, { projectId: 1, title: 'Speed up the CI cache', body: '', source: 'chat', status: 'running', kind: 'task', parentChatId: 11, createdAt: '2026-11-25 13:30:00.000', updatedAt: '2026-11-25 14:31:00.000' }),
    row('run', 64, { projectId: 1, taskId: 64, workflow: 'delivery', currentStep: 'check:Ran tests', status: 'running', startedAt: '2026-11-25 13:35:00.000', title: 'Speed up the CI cache', workflowSnapshot: '', engineState: JSON.stringify({ crew: { checkers: [{ name: 'Ran tests' }] } }), baseBranch: 'main', costUSD: 1.84 }),
    row('runStep', 95, { runId: 64, stepId: 'check:Ran tests', iteration: 1, status: 'running', costUSD: 0.42, startedAt: '2026-11-25 14:25:00.000' }),
    row('agent', 28, { projectId: 1, runId: 64, role: 'checker', name: 'Checker 28', status: 'running', model: 'sonnet', createdAt: '2026-11-25 14:25:00.000', updatedAt: '2026-11-25 14:31:00.000' }),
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
      { ...tool('r6', 'Bash', 'npx playwright test --project=mobile-chromium --grep "mobile menu opens and closes" --reporter=line --retries=2', []), isFinished: false },
    ] },
]
const COMMANDER_ACTIVITY = [
  { id: 'activity-1-1', agentId: 1, agentName: 'Commander', role: 'commander', startedAt: '2026-11-25T14:30:10Z', updatedAt: '2026-11-25T14:30:50Z', isRunning: false, failureCount: 0,
    actions: [{ kind: 'read', key: 'read', label: 'Read 2 files', count: 2, files: ['AGENTS.md', 'src/api/router.ts'] }, { kind: 'searched', key: 'searched', label: 'Searched once', count: 1 }],
    tools: [tool('c1', 'Read', 'AGENTS.md', ['read']), tool('c2', 'Read', 'src/api/router.ts', ['read']), tool('c3', 'Grep', 'rateLimit', ['searched'])] },
  { id: 'activity-1-2', agentId: 1, agentName: 'Commander', role: 'commander', startedAt: '2026-11-25T14:31:05Z', updatedAt: '2026-11-25T14:31:40Z', isRunning: true, failureCount: 0,
    actions: [
      { kind: 'ranTests', key: 'ranTests', label: 'Ran tests', count: 1 }, { kind: 'read', key: 'read', label: 'Read 1 file', count: 1, files: ['src/api/limits.ts'] },
      { kind: 'ranCommands', key: 'ranCommands', label: 'Ran 1 command', count: 1 },
    ],
    tools: [
      tool('c4', 'Bash', 'npm test -- api', ['ranTests']), tool('c5', 'Read', 'src/api/limits.ts', ['read']),
      { ...tool('c6', 'Bash', 'git log --oneline -10 -- src/api', ['ranCommands']), isFinished: false },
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
const PRIMARY_ID = JSON.parse(lines[0]).welcome._0.daemon.id
const FLEET_ID = '7A11CE00-0000-4000-8000-0000000000F1'
const FLEET_LIST = [
  { destination: 'local', daemon: PRIMARY_ID, state: 'connected' },
  { destination: 'dev@macserver', name: 'macserver', daemon: FLEET_ID, state: 'connected' },
]
const FLEET_HEALTH = { ...HOST_HEALTH, cpuPercent: 22, load1: 3.1, load5: 2.8, memoryPercent: 41, memoryPressure: 'normal', diskPercent: 37, level: 'green', problems: [] }

function fleetLine(line) {
  const message = JSON.parse(line)
  if (message.welcome) message.welcome._0.daemon = { ...message.welcome._0.daemon, id: FLEET_ID, name: 'macserver' }
  if (message.live) {
    message.live._0.environment = { ...message.live._0.environment, hostName: 'macserver.local' }
    message.live._0.hostHealth = { ...FLEET_HEALTH, sampledAt: new Date().toISOString().replace(/\.\d+Z$/, 'Z') }
  }
  return JSON.stringify(message)
}

function fleetBatch(seq) {
  const project = (id, name) => row('project', id, { name, path: `/Users/dev/code/${name}`, host: null, isOpen: 1, createdAt: '2026-11-01 09:00:00.000', lastOpenedAt: '2026-11-25 09:00:00.000', settings: '{}' })
  const task = (id, projectId, title, kind, status, updatedAt) => row('task', id, {
    projectId, title, body: '', source: 'chat', status, kind, chatModel: 'opus', chatEffort: 'high', createdAt: '2026-11-25 09:00:00.000', updatedAt, viewedAt: '2026-11-25 09:00:00.000',
  })
  const message = (id, taskId, kind, text, createdAt) => row('chatMessage', id, { projectId: taskId === 43 ? 3 : 2, taskId, kind, text, createdAt })
  const changes = [
    ...[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11].map((id) => ({ table: 'task', op: 'delete', rowID: id })),
    { table: 'project', op: 'delete', rowID: 1 }, { table: 'project', op: 'delete', rowID: 4 },
    project(2, 'render-farm'), project(3, 'telemetry'),
    task(40, 2, 'Commander', 'chat', 'incoming', '2026-11-25 14:30:00.000'),
    task(41, 2, 'Move the GPU queue to the new scheduler', 'task', 'waitingOnYou', '2026-11-25 14:48:00.000'),
    task(42, 3, 'Commander', 'chat', 'incoming', '2026-11-25 12:00:00.000'),
    task(43, 3, 'Sample traces at 10% in production', 'task', 'incoming', '2026-11-25 13:10:00.000'),
    message(400, 41, 'user', 'Move the GPU render queue onto the new scheduler and keep the old one as a fallback.', '2026-11-25 14:20:00.000'),
    message(401, 41, 'agent', 'The scheduler is wired in behind a flag. Before I switch it on: should long renders keep their current priority?', '2026-11-25 14:48:00.000'),
    message(402, 43, 'user', 'Sample traces at 10% in production', '2026-11-25 13:00:00.000'),
    row('chatRequest', 400, {
      projectId: 2, taskId: 41, kind: 'question', title: 'Long renders', body: '', status: 'open', createdAt: '2026-11-25 14:48:00.000',
      questions: JSON.stringify([{ question: 'Should long renders keep their current priority?', options: ['Keep priority', 'Queue like the rest'] }]),
    }),
    message(403, 43, 'agent', 'Done: the sampler reads TRACE_SAMPLE_RATE and defaults to 0.1.', '2026-11-25 13:10:00.000'),
  ].map((change, index) => ({ ...change, seq: seq + index + 1 }))
  return JSON.stringify({ changes: { _0: { changes, seq: seq + changes.length } } })
}

const ANSWERS = { 'fleet.list': FLEET_LIST, 'chat.clearedHistory': CLEARED_HISTORY, 'run.diffSummary': DIFF, 'chat.approveSpec': 1, 'chat.updateSpecWorker': { version: 1, criteria: 2 }, 'chat.stopTask': { stoppedAt: '2026-11-25T14:12:00Z' }, 'run.push': 'Pushed.', 'chat.repoRating': RATING_DETAIL, 'run.criteria': CRITERIA, 'project.originStatus': ORIGIN_STATUS, 'project.push': { ok: true, output: 'To origin: main -> main' } }

const STEP_MS = Number(process.env.DEMO_DIAGNOSTICS_STEP_MS ?? 1500)
const machineOverrides = {}

function sendReport(socket, report) {
  machineOverrides.diagnostics = report
  socket.send(JSON.stringify({ event: { _0: { machineDiagnostics: { _0: report } } } }))
}

function runDiagnostics(socket, id) {
  const startedAt = new Date().toISOString().replace(/\.\d+Z$/, 'Z')
  let finished = 0
  sendReport(socket, demoReport(finished, startedAt))
  const timer = setInterval(() => {
    finished += 1
    const report = demoReport(finished, startedAt)
    sendReport(socket, report)
    if (finished < DEMO_CHECK_COUNT) return
    clearInterval(timer)
    const ok = Buffer.from(JSON.stringify(report)).toString('base64')
    socket.send(JSON.stringify({ result: { _0: { id, ok } } }))
  }, STEP_MS)
}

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

const sockets = new WebSocketServer({ server })
sockets.on('connection', (socket, request) => {
  const url = new URL(request.url ?? '', 'http://localhost')
  if (url.searchParams.get('token') !== TOKEN) {
    socket.close(4401, 'unauthorized')
    return
  }
  const fleet = url.pathname.startsWith('/ws/fleet/')
  if (url.pathname !== '/ws' && url.pathname !== `/ws/fleet/${FLEET_ID}`) {
    socket.close(4404, 'Unknown machine')
    return
  }
  socket.on('message', (data) => {
    const message = JSON.parse(data.toString())
    const seq = JSON.parse(lines[1]).snapshotBegin._0.seq
    if (message.hello && fleet) {
      for (const line of lines) socket.send(fleetLine(line))
      socket.send(fleetBatch(seq))
    } else if (message.hello) {
      for (const line of lines) socket.send(withHostHealth(line))
      socket.send(demoBatch(seq))
    } else if (message.command) {
      const { id, name, args } = message.command._0
      const parsed = JSON.parse(Buffer.from(args, 'base64').toString())
      if (name === 'approval.answerQuestion' || name === 'chat.setModel') return
      if (name === 'machine.runDiagnostics') return runDiagnostics(socket, id)
      const answer = name === 'machine.detail' ? demoDetail(machineOverrides)
        : name === 'machine.fix' ? (parsed.fixID === 'showTopApps' ? { topApps: DEMO_TOP_APPS } : {})
          : name === 'machine.report' ? { text: DEMO_REPORT_TEXT }
            : name === 'chat.startFixChats' ? parsed.fixIDs.map((_, index) => 100 + index)
        : name === 'chat.activity' ? (parsed.chatID === 3 ? ACTIVITY : parsed.chatID === 11 ? COMMANDER_ACTIVITY : [])
        : name === 'chat.mainChat' && MERGE_QUEUE_CHATS[parsed.projectID] ? { id: MERGE_QUEUE_CHATS[parsed.projectID], projectId: parsed.projectID, kind: 'chat' }
          : ANSWERS[name] ?? {}
      const ok = Buffer.from(JSON.stringify(answer)).toString('base64')
      socket.send(JSON.stringify({ result: { _0: { id, ok } } }))
    } else if (message.file) {
      const { requestID, kind } = message.file._0
      if (kind === 'evidence') {
        socket.send(JSON.stringify({ fileChunk: { _0: { requestID, offset: 0, data: SHOT_PNG.toString('base64'), end: true, caughtUp: false } } }))
        return
      }
      const text = Buffer.from('## Summary\nCheck that one e2e test covers sign-up to checkout.\n').toString('base64')
      socket.send(JSON.stringify({ fileChunk: { _0: { requestID, offset: 0, data: text, end: true, caughtUp: false } } }))
    }
  })
})

server.listen(port, '127.0.0.1', () => {
  const address = server.address()
  const actualPort = typeof address === 'object' && address ? address.port : port
  console.log(`Demo daemon on http://127.0.0.1:${actualPort} (pairing code 123456)`)
})
