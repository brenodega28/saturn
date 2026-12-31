import type { FinishProgress, LiveState, SpecDraftInfo, SpecTaskInfo, SpecWorkerArgs, TaskActivityLine } from './protocol'
import type { ChatStage, ChatSummary } from './chats'
import { hostDisplayName } from './format'
import { chatOfAgent, chatOwner, needsAttention, ownerKind, ownerTitle } from './chats'
import type { Agent, Chat, ChatRequest, ChatMessage, Pipeline, Records, Run, RunHold, RunStep } from './records'
import { agentKind, isActiveRun, isUnansweredPermission, ownsChat, PIPELINE_MAX_ROUNDS, recordIndexes, runPipeline } from './records'

export type Tone = 'need' | 'stuck' | 'build' | 'review' | 'done' | 'idle'

export type SpecInfo = Pick<SpecDraftInfo, 'version' | 'criteria' | 'url' | 'brief' | 'criteriaText' | 'draftId' | 'projectName' | 'host' | 'workers' | 'tasks' | 'majorTaskId'>

export type ThreadItem =
  | { type: 'user'; id: string; at: Date; message: ChatMessage }
  | { type: 'agent'; id: string; at: Date; message: ChatMessage }
  | { type: 'note'; id: string; at: Date; text: string }
  | { type: 'spec'; id: string; at: Date; message: ChatMessage; info: SpecInfo }
  | { type: 'proposal'; id: string; at: Date; message: ChatMessage }
  | { type: 'permission'; id: string; at: Date; message: ChatMessage }
  | { type: 'repoRating'; id: string; at: Date; message: ChatMessage }
  | { type: 'question'; id: string; at: Date; request: ChatRequest }
  | { type: 'approval'; id: string; at: Date; request: ChatRequest }
  | { type: 'problem'; id: string; at: Date; request: ChatRequest }
  | { type: 'planLimit'; id: string; at: Date; request: ChatRequest }
  | { type: 'events'; id: string; at: Date; run: Run; events: RunEvent[] }
  | { type: 'activity'; id: string; at: Date; line: TaskActivityLine }
  | { type: 'taskCard'; id: string; at: Date; task: Chat; item: ThreadItem }

function isFailedFinish(hold: RunHold | null): boolean {
  return hold?.stepId === 'end' && (hold.reason === 'step_failed' || hold.reason === 'timed_out')
}

export function shownFinishProgress(run: Run, hold: RunHold | null, live: Pick<LiveState, 'finishProgress' | 'mergeQueue'>): FinishProgress | null {
  const reported = live.finishProgress.find((progress) => progress.runId === run.id)
  if (hold) {
    if (!isFailedFinish(hold)) return null
    const error = reported?.phase === 'failed' ? reported.error : undefined
    return { runId: run.id, phase: 'failed', error: error ?? run.lastError ?? hold.message }
  }
  if (run.status === 'queuedToMerge') {
    const position = live.mergeQueue.find((entry) => entry.runId === run.id)?.position ?? reported?.position
    return { runId: run.id, phase: 'queued', position }
  }
  if ((run.status === 'running' || run.status === 'pending') && run.currentStep === 'end') {
    return reported && reported.phase !== 'failed' ? reported : { runId: run.id, phase: 'preparingDelivery' }
  }
  return null
}

export function finishProgressLabel(progress: FinishProgress): string {
  switch (progress.phase) {
    case 'preparingDelivery': return 'Preparing the delivery branch…'
    case 'queueing': return 'Adding to the merge queue…'
    case 'queued': return progress.position ? `Queued to merge (#${progress.position})` : 'Queued to merge'
    case 'failed': return progress.error ?? 'Finishing failed.'
  }
}

export interface RunEvent {
  id: string
  title: string
  detail: string
  tone: Tone
  kind: Exclude<ReturnType<typeof agentKind>, never>
  agent?: Agent
}

function stepTitle(stepID: string, pipeline: Pipeline): string {
  const step = pipeline.steps.find((candidate) => candidate.id === stepID)
  if (step?.title) return step.title
  return stepID.replace(/[_-]+/g, ' ').replace(/^\w/, (letter) => letter.toUpperCase())
}

function outcomeTitle(outcome: string): string {
  return outcome.replace(/[_-]+/g, ' ').replace(/^\w/, (letter) => letter.toUpperCase())
}

function stepTone(status: string): Tone {
  switch (status) {
    case 'running': return 'build'
    case 'waitingOnYou': return 'need'
    case 'succeeded': return 'done'
    case 'failed': return 'stuck'
    default: return 'idle'
  }
}

function statusTitle(status: string): string {
  switch (status) {
    case 'running': return 'Running'
    case 'waitingOnYou': return 'Waiting for you'
    case 'succeeded': return 'Done'
    case 'failed': return 'Failed'
    case 'cancelled': return 'Cancelled'
    case 'interrupted': return 'Interrupted'
    case 'queuedToMerge': return 'Queued to merge'
    default: return status
  }
}

function stepSummary(step: RunStep): string | undefined {
  if (!step.output) return undefined
  try {
    const output = JSON.parse(step.output) as { summary?: string; verdict?: { summary?: string } }
    return output.summary ?? output.verdict?.summary ?? undefined
  } catch {
    return undefined
  }
}

export function specTargetLabel(info: Pick<SpecInfo, 'projectName' | 'host'>): string | undefined {
  if (!info.projectName) return undefined
  return info.host ? `${info.projectName} · SSH · ${hostDisplayName(info.host)}` : info.projectName
}

function specInfo(message: ChatMessage): SpecInfo {
  try {
    const info = JSON.parse(message.text) as Partial<SpecInfo>
    const criteriaText = Array.isArray(info.criteriaText) ? info.criteriaText.filter((text) => typeof text === 'string' && text.trim()) : []
    return {
      version: info.version ?? 1, criteria: info.criteria ?? 0, url: info.url,
      brief: typeof info.brief === 'string' && info.brief.trim() ? info.brief : undefined,
      criteriaText: criteriaText.length > 0 ? criteriaText : undefined,
      draftId: info.draftId, projectName: info.projectName, host: info.host, workers: specWorkers(info.workers), tasks: specTasks(info.tasks),
      majorTaskId: typeof info.majorTaskId === 'number' ? info.majorTaskId : undefined,
    }
  } catch {
    return { version: 1, criteria: 0 }
  }
}

function specTasks(value: unknown): SpecTaskInfo[] | undefined {
  if (!Array.isArray(value)) return undefined
  const tasks = value
    .filter((task) => typeof task?.key === 'string' && typeof task?.title === 'string')
    .map((task): SpecTaskInfo => ({
      key: task.key, title: task.title, brief: typeof task.brief === 'string' ? task.brief : '',
      dependsOn: Array.isArray(task.dependsOn) ? task.dependsOn.filter((key: unknown): key is string => typeof key === 'string') : [],
      workers: specWorkers(task.workers) ?? [],
      ...(typeof task.taskId === 'number' ? { taskId: task.taskId } : {}),
      ...(typeof task.status === 'string' ? { status: task.status } : {}),
      ...(typeof task.stage === 'string' ? { stage: task.stage } : {}),
    }))
  return tasks.length > 0 ? tasks : undefined
}

function specWorkers(value: unknown): SpecWorkerArgs[] | undefined {
  if (!Array.isArray(value)) return undefined
  const workers = value
    .filter((worker): worker is SpecWorkerArgs => typeof worker?.name === 'string' && typeof worker?.role === 'string')
    .map((worker) => ({
      ...worker,
      leadRole: typeof worker.leadRole === 'string' ? worker.leadRole : undefined,
      leadModel: typeof worker.leadModel === 'string' ? worker.leadModel : undefined,
    }))
  return workers.length > 0 ? workers : undefined
}

export function workerChanged(worker: SpecWorkerArgs): boolean {
  const roleChanged = worker.leadRole !== undefined && worker.role !== worker.leadRole
  const modelChanged = worker.leadModel !== undefined && worker.model !== worker.leadModel
  return roleChanged || modelChanged
}

export interface GateFindingView {
  kind: string
  severity: 'blocking' | 'warning'
  title: string
  detail: string
  agentName?: string
  value?: number
  limit?: number
  files: { path: string; note?: string }[]
}

function finiteNumber(value: unknown): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined
}

export function gateFindings(output: string | null | undefined): GateFindingView[] {
  if (!output) return []
  let parsed: unknown
  try {
    parsed = JSON.parse(output)
  } catch {
    return []
  }
  const root = parsed as { gates?: { findings?: unknown }; findings?: unknown } | null
  const list = root?.gates?.findings ?? root?.findings
  if (!Array.isArray(list)) return []
  return list.flatMap((raw): GateFindingView[] => {
    if (!raw || typeof raw.title !== 'string') return []
    const files: { path: string; note?: string }[] = Array.isArray(raw.files)
      ? raw.files
          .filter((file: { path?: unknown }) => typeof file?.path === 'string')
          .map((file: { path: string; note?: unknown }) => ({ path: file.path, note: typeof file.note === 'string' ? file.note : undefined }))
      : []
    if (files.length === 0 && typeof raw.file === 'string') {
      files.push({ path: raw.file, note: typeof raw.line === 'number' ? `:${raw.line}` : undefined })
    }
    return [{
      kind: typeof raw.kind === 'string' ? raw.kind : 'other',
      severity: raw.severity === 'blocking' ? 'blocking' : 'warning',
      title: raw.title,
      detail: typeof raw.detail === 'string' ? raw.detail : '',
      agentName: typeof raw.agentName === 'string' ? raw.agentName : undefined,
      value: finiteNumber(raw.value),
      limit: finiteNumber(raw.limit),
      files,
    }]
  })
}

function runEvents(records: Records, run: Run): RunEvent[] {
  const indexes = recordIndexes(records)
  const rawSteps = indexes.stepsByRun.get(run.id)
  if (!rawSteps || rawSteps.length === 0) return []
  const pipeline = runPipeline(run)
  const agents = indexes.agentsByRun.get(run.id) ?? []
  const agentByStep = new Map<number, Agent>()
  for (const agent of agents) {
    if (agent.runStepId !== null && !agentByStep.has(agent.runStepId)) agentByStep.set(agent.runStepId, agent)
  }
  return [...rawSteps]
    .sort((a, b) => a.startedAt.getTime() - b.startedAt.getTime() || a.id - b.id)
    .map((step) => {
      const agent = agentByStep.get(step.id)
      const definition = pipeline.steps.find((candidate) => candidate.id === step.stepId)
      const name = agent?.name ?? stepTitle(step.stepId, pipeline)
      const status = step.outcome ? outcomeTitle(step.outcome) : statusTitle(step.status)
      const title = agent && stepTitle(step.stepId, pipeline) !== name ? `${name} · ${stepTitle(step.stepId, pipeline)}` : name
      return {
        id: `step-${step.id}`, title, detail: stepSummary(step) ?? status, tone: stepTone(step.status),
        kind: agent ? agentKind(agent) : definition?.agent ?? (definition?.kind === 'check' || definition?.kind === 'checks' || definition?.kind === 'gates' || !definition ? 'checker' : 'builder'),
        agent,
      }
    })
}

function byTimeThenID(a: ChatMessage, b: ChatMessage): number {
  return a.createdAt.getTime() - b.createdAt.getTime() || a.id - b.id
}

export function chatThread(records: Records, chatID: number, activity: TaskActivityLine[] = []): ThreadItem[] {
  const items = ownThread(records, chatID, activity)
  const cards = childTaskCards(records, chatID)
  return cards.length === 0 ? items : [...items, ...cards]
}

function ownThread(records: Records, chatID: number, activity: TaskActivityLine[]): ThreadItem[] {
  const indexes = recordIndexes(records)
  const clearedAt = indexes.chatById.get(chatID)?.lastClearedAt
  const beforeClear = (at: Date) => clearedAt != null && at.getTime() <= clearedAt.getTime()
  const items: ThreadItem[] = []
  let awaitingReply: ThreadItem[] = []
  const placeAwaitingReply = (at?: Date) => {
    for (const card of awaitingReply) items.push(at ? { ...card, at } : card)
    awaitingReply = []
  }
  const ownMessages = indexes.messagesByTask.get(chatID)
  if (ownMessages && ownMessages.length > 0) {
    for (const message of [...ownMessages].sort(byTimeThenID)) {
      const base = { id: `m-${message.id}`, at: message.createdAt, message }
      if (message.kind === 'specDraft' || message.kind === 'proposal') {
        awaitingReply.push(message.kind === 'specDraft' ? { type: 'spec', ...base, info: specInfo(message) } : { type: 'proposal', ...base })
        continue
      }
      if (message.kind === 'agent') {
        items.push({ type: 'agent', ...base })
        placeAwaitingReply(message.createdAt)
        continue
      }
      if (message.kind !== 'permission') placeAwaitingReply()
      switch (message.kind) {
        case 'user': items.push({ type: 'user', ...base }); break
        case 'permission': items.push({ type: 'permission', ...base }); break
        case 'repoRating': items.push({ type: 'repoRating', ...base }); break
        case 'note':
        case 'specFeedback': {
          items.push({ type: 'note', id: base.id, at: base.at, text: message.text })
          break
        }
        default: break
      }
    }
  }
  placeAwaitingReply()
  const ownRequests = indexes.requestsByTask.get(chatID)
  if (ownRequests) {
    for (const request of ownRequests) {
      if (request.status !== 'open' && beforeClear(request.resolvedAt ?? request.createdAt)) continue
      const base = { id: `r-${request.id}`, at: request.createdAt, request }
      if (request.kind === 'question') items.push({ type: 'question', ...base })
      else if (request.kind === 'approval' || request.kind === 'gate') items.push({ type: 'approval', ...base })
      else if (request.kind === 'failure' || request.kind === 'loop_limit') items.push({ type: 'problem', ...base })
      else if (request.kind === 'plan_limit') items.push({ type: 'planLimit', ...base })
      else if (request.kind === 'notice' && request.status === 'open') items.push({ type: 'note', id: base.id, at: base.at, text: request.title })
    }
  }
  const ownRuns = indexes.runsByTask.get(chatID)
  if (ownRuns) {
    for (const run of ownRuns) {
      if (!isActiveRun(run) && beforeClear(run.endedAt ?? run.startedAt)) continue
      const events = runEvents(records, run)
      if (events.length > 0) items.push({ type: 'events', id: `run-${run.id}`, at: run.startedAt, run, events })
    }
  }
  for (const line of activity) {
    if (!line.isRunning) items.push({ type: 'activity', id: line.id, at: line.startedAt, line })
  }
  const order = new Map<ThreadItem, number>()
  for (let index = 0; index < items.length; index++) order.set(items[index], index)
  items.sort((a, b) => a.at.getTime() - b.at.getTime() || order.get(a)! - order.get(b)!)
  if (activity.length === 0) return items
  const running = activity
    .filter((line) => line.isRunning)
    .sort((a, b) => a.startedAt.getTime() - b.startedAt.getTime())
    .map((line): ThreadItem => ({ type: 'activity', id: line.id, at: line.startedAt, line }))
  return running.length === 0 ? items : [...items, ...running]
}

const spendNoticeTitles = new Set([10, 25, 50, 75, 100].map((milestone) => `This chat has passed $${milestone}`))

function isSpendNotice(request: ChatRequest): boolean {
  return request.kind === 'notice' && spendNoticeTitles.has(request.title)
}

function liveItems(records: Records, taskID: number): ThreadItem[] {
  const indexes = recordIndexes(records)
  const items: ThreadItem[] = []
  const requests = indexes.requestsByTask.get(taskID)
  if (requests) {
    for (const request of requests) {
      if (request.status !== 'open' || isSpendNotice(request)) continue
      const base = { id: `r-${request.id}`, at: request.createdAt, request }
      if (request.kind === 'question') items.push({ type: 'question', ...base })
      else if (request.kind === 'approval' || request.kind === 'gate') items.push({ type: 'approval', ...base })
      else if (request.kind === 'failure' || request.kind === 'loop_limit') items.push({ type: 'problem', ...base })
      else if (request.kind === 'plan_limit') items.push({ type: 'planLimit', ...base })
      else if (request.kind === 'notice') items.push({ type: 'note', id: base.id, at: base.at, text: request.title })
    }
  }
  const stats = indexes.messageStatsByTask.get(taskID)
  const messages = stats && stats.unansweredPermissions > 0 ? indexes.messagesByTask.get(taskID) : undefined
  if (messages) {
    for (const message of messages) {
      if (!isUnansweredPermission(message)) continue
      items.push({ type: 'permission', id: `m-${message.id}`, at: message.createdAt, message })
    }
  }
  return items.length > 1 ? items.sort((a, b) => a.at.getTime() - b.at.getTime()) : items
}

function childTaskCards(records: Records, chatID: number): ThreadItem[] {
  const children = recordIndexes(records).childTasksByParent.get(chatID)
  if (!children || children.length === 0) return []
  const groups: Array<{ task: Chat; items: ThreadItem[] }> = []
  for (const task of children) {
    const items = liveItems(records, task.id)
    if (items.length > 0) groups.push({ task, items })
  }
  if (groups.length === 0) return []
  groups.sort((a, b) => a.items[0].at.getTime() - b.items[0].at.getTime() || a.task.id - b.task.id)
  const cards: ThreadItem[] = []
  for (const { task, items } of groups) {
    for (const item of items) {
      cards.push({ type: 'taskCard', id: `task-${task.id}-${item.id}`, at: item.at, task, item })
    }
  }
  return cards
}

interface CheckRow {
  name: string
  status: 'passed' | 'failed' | 'running'
  durationSeconds: number
}

type ChecksState =
  | { kind: 'waitingForWorkers' }
  | { kind: 'notStarted' }
  | { kind: 'running'; round: number }
  | { kind: 'failed'; round: number; maxRounds: number }
  | { kind: 'exhausted'; round: number }
  | { kind: 'passed'; count: number }

export interface ChatChecks {
  state: ChecksState
  rows: CheckRow[]
}

interface CheckReport {
  results: Array<{ name: string; status: string; durationSeconds: number }>
}

function checkReports(step: RunStep): CheckReport[] {
  if (!step.output) return []
  try {
    return (JSON.parse(step.output) as { checks?: CheckReport[] }).checks ?? []
  } catch {
    return []
  }
}

export function chatChecks(run: Run | null, steps: RunStep[], hold: RunHold | null, hasWorkers: boolean): ChatChecks {
  const idle: ChatChecks = { state: { kind: hasWorkers ? 'notStarted' : 'waitingForWorkers' }, rows: [] }
  if (!run) return idle
  const pipeline = runPipeline(run)
  const isCheck = (step: RunStep) => pipeline.steps.find((candidate) => candidate.id === step.stepId)?.kind === 'checks'
  const checkSteps = steps
    .filter((step) => step.runId === run.id && (isCheck(step) || checkReports(step).length > 0))
    .sort((a, b) => a.startedAt.getTime() - b.startedAt.getTime() || a.id - b.id)
  const latest = checkSteps.at(-1)
  if (!latest) return idle
  const reports = [...checkSteps].reverse().map(checkReports).find((list) => list.length > 0) ?? []
  const running = latest.status === 'running'
  const order: string[] = []
  const merged = new Map<string, CheckRow>()
  for (const result of reports.flatMap((report) => report.results)) {
    if (!merged.has(result.name)) order.push(result.name)
    const row = merged.get(result.name) ?? { name: result.name, status: 'passed' as const, durationSeconds: 0 }
    if (result.status !== 'passed') row.status = 'failed'
    row.durationSeconds = Math.max(row.durationSeconds, result.durationSeconds ?? 0)
    merged.set(result.name, row)
  }
  const rows = order.map((name) => ({ ...merged.get(name)!, ...(running ? { status: 'running' as const } : {}) }))
  const round = latest.iteration
  if (hold && hold.reason === 'step_failed' && pipeline.steps.find((step) => step.id === hold.stepId)?.kind === 'checks') {
    return { state: { kind: 'exhausted', round }, rows }
  }
  if (running) return { state: { kind: 'running', round }, rows }
  const maxRounds = PIPELINE_MAX_ROUNDS
  const passed = reports.every((report) => report.results.every((result) => result.status === 'passed'))
  if (reports.length === 0 || passed) return { state: { kind: 'passed', count: rows.length }, rows }
  return { state: { kind: 'failed', round, maxRounds }, rows }
}

export function checksLabel(checks: ChatChecks): string {
  const passed = checks.rows.filter((row) => row.status === 'passed').length
  switch (checks.state.kind) {
    case 'waitingForWorkers': return 'Waiting for workers'
    case 'notStarted': return 'Not run yet'
    case 'running': return `Running · round ${checks.state.round}`
    case 'failed': return `${passed} of ${checks.rows.length} passed`
    case 'exhausted': return `Failed after ${checks.state.round} rounds`
    case 'passed': return checks.state.count > 0 ? `${checks.state.count} of ${checks.state.count} passed` : 'Passed'
  }
}

export const STAGE_NAMES = ['Plan', 'Build', 'Review', 'Merge']

export function stageIndex(stage: ChatStage, hasRun: boolean): number {
  switch (stage) {
    case 'idle':
    case 'waiting':
    case 'dropped':
      return 0
    case 'needsYou':
    case 'stuck':
      return hasRun ? 1 : 0
    case 'building': return 1
    case 'inReview': return 2
    case 'readyToMerge':
    case 'queuedToMerge':
      return 3
    case 'finished':
    case 'done':
      return STAGE_NAMES.length
  }
}

export interface ReviewReady {
  run: Run
  summary: string | null
  requestID: number | null
  needsApproval: boolean
}

export function reviewReady(records: Records, summary: ChatSummary): ReviewReady | null {
  const run = summary.latestRun
  if (!run) return null
  const hold = summary.hold
  const finishedUnmerged = run.status === 'succeeded' && !run.mergedAt && !run.pushedAt && (run.deliveryBranch !== null || (run.filesChanged ?? 0) > 0)
  const waitingApproval = hold?.reason === 'approval'
  if (!finishedUnmerged && !waitingApproval) return null
  const rawSteps = recordIndexes(records).stepsByRun.get(run.id) ?? []
  const steps = [...rawSteps].sort((a, b) => b.startedAt.getTime() - a.startedAt.getTime())
  const text = steps.map(stepSummary).find((value) => value) ?? null
  return { run, summary: text ?? hold?.message ?? null, requestID: hold?.requestId ?? null, needsApproval: waitingApproval }
}

export interface Activity {
  agent?: Agent
  kind: ReturnType<typeof agentKind>
  text: string
}

export function ownerActivityRunning(lines: TaskActivityLine[] | undefined, ownerID: number | undefined): boolean {
  if (ownerID === undefined) return false
  return (lines ?? []).some((line) => line.agentId === ownerID && line.isRunning)
}

export function currentActivity(records: Records, summary: ChatSummary, live: Pick<LiveState, 'agents'>, lines?: TaskActivityLine[]): Activity | null {
  const owner = chatOwner(records, summary.chat.id)
  const liveOwner = owner ? live.agents.get(owner.id) : undefined
  const title = ownerTitle(summary)
  if (owner && liveOwner?.isRunning && !ownerActivityRunning(lines, owner.id)) return { agent: owner, kind: agentKind(owner), text: `${title} is thinking` }
  for (const worker of summary.workers) {
    if (!live.agents.get(worker.id)?.isRunning) continue
    const doing = firstLine(worker.task)
    return { agent: worker, kind: agentKind(worker), text: doing ? `${worker.name} is working on ${lowerFirst(doing)}` : `${worker.name} is working` }
  }
  if (owner && liveOwner?.isQueued) return { agent: owner, kind: agentKind(owner), text: `${title} is queued` }
  return null
}

function lowerFirst(text: string): string {
  return text.replace(/^[A-Z](?![A-Z])/, (letter) => letter.toLowerCase())
}

export function firstLine(text: string): string {
  return (text.split('\n').find((line) => line.trim()) ?? '').trim()
}

export type WorkerState = 'working' | 'queued' | 'needsYou' | 'stuck' | 'done' | 'idle' | 'stopped'

export function workerState(agent: Agent, live: Pick<LiveState, 'agents'>): WorkerState {
  const state = live.agents.get(agent.id)
  if (state?.isRunning) return 'working'
  if (state?.isQueued) return 'queued'
  switch (agent.status) {
    case 'needsInput': return 'needsYou'
    case 'failed':
    case 'interrupted':
      return 'stuck'
    case 'working':
    case 'reviewing':
      return 'working'
    case 'stopped': return 'stopped'
    case 'idle': return agent.runId !== null ? 'done' : 'idle'
    default: return 'idle'
  }
}

export const WORKER_LABEL: Record<WorkerState, string> = {
  working: 'Working', queued: 'Queued', needsYou: 'Needs you', stuck: 'Stuck', done: 'Done', idle: 'Idle', stopped: 'Stopped',
}

export const WORKER_TONE: Record<WorkerState, Tone> = {
  working: 'build', queued: 'idle', needsYou: 'need', stuck: 'stuck', done: 'done', idle: 'idle', stopped: 'idle',
}

export interface LogEntry {
  id: string
  at: Date
  who: string
  kind: ReturnType<typeof agentKind>
  busy: boolean
  tag: string
  tone: Tone
  text: string
}

const REQUEST_TITLES: Record<string, string> = {
  question: 'Question', pin_review: 'Pins', approval: 'Approval', failure: 'Failed', notice: 'Notice',
  loop_limit: 'Loop limit', plan_limit: 'Plan limit', budget: 'Budget', gate: 'Gates', permission: 'Permission',
}

export function chatLog(records: Records, summary: ChatSummary, live: Pick<LiveState, 'agents'>): LogEntry[] {
  const chat = summary.chat
  const who = ownerTitle(summary)
  const kind = ownerKind(summary)
  const entries: LogEntry[] = [{
    id: 'chat', at: chat.createdAt, who, kind, busy: false, tag: 'Started', tone: 'idle', text: `Chat opened in ${summary.project.name}`,
  }]
  const indexes = recordIndexes(records)
  const agentsByID = indexes.agentById
  for (const run of indexes.runsByTask.get(chat.id) ?? []) {
    const pipeline = runPipeline(run)
    entries.push({ id: `run-${run.id}`, at: run.startedAt, who, kind, busy: false, tag: 'Started', tone: 'build', text: `${run.title || 'Run'} started` })
    if (run.endedAt) {
      const [tag, tone]: [string, Tone] = run.status === 'succeeded' ? ['Finished', 'done'] : run.status === 'failed' ? ['Failed', 'stuck']
        : run.status === 'cancelled' || run.status === 'interrupted' ? ['Stopped', 'idle'] : ['Ended', 'idle']
      entries.push({ id: `run-end-${run.id}`, at: run.endedAt, who, kind, busy: false, tag, tone, text: run.outcome ? outcomeTitle(run.outcome) : run.title || 'Run' })
    }
    const runAgents = indexes.agentsByRun.get(run.id) ?? []
    const agentByStep = new Map<number, Agent>()
    for (const agent of runAgents) {
      if (agent.runStepId !== null && !agentByStep.has(agent.runStepId)) agentByStep.set(agent.runStepId, agent)
    }
    for (const step of indexes.stepsByRun.get(run.id) ?? []) {
      const agent = agentByStep.get(step.id)
      const definition = pipeline.steps.find((candidate) => candidate.id === step.stepId)
      const isCheck = definition?.kind === 'checks' || definition?.kind === 'gates' || !definition
      const status = step.outcome ? outcomeTitle(step.outcome) : statusTitle(step.status)
      const title = stepTitle(step.stepId, pipeline)
      entries.push({
        id: `step-${step.id}`, at: step.endedAt ?? step.startedAt, who: agent?.name ?? 'Saturn',
        kind: agent ? agentKind(agent) : isCheck ? 'checker' : 'builder', busy: step.status === 'running',
        tag: isCheck ? (step.status === 'succeeded' ? 'Checks ✓' : step.status === 'failed' ? 'Checks ✕' : 'Checks') : title,
        tone: stepTone(step.status), text: isCheck ? `${title} · ${status}` : stepSummary(step) ?? status,
      })
    }
  }
  for (const request of indexes.requestsByTask.get(chat.id) ?? []) {
    const agent = request.agentId !== null ? agentsByID.get(request.agentId) : undefined
    const open = request.status === 'open'
    entries.push({
      id: `request-${request.id}`, at: request.createdAt, who: agent?.name ?? who, kind: agent ? agentKind(agent) : kind, busy: false,
      tag: REQUEST_TITLES[request.kind] ?? 'Request', tone: request.kind === 'failure' ? 'stuck' : open && request.kind !== 'notice' ? 'need' : 'idle',
      text: request.title,
    })
  }
  for (const worker of summary.workers) {
    entries.push({
      id: `worker-${worker.id}`, at: worker.createdAt, who: worker.name, kind: agentKind(worker), busy: workerState(worker, live) === 'working',
      tag: 'Started', tone: 'build', text: worker.branch ? `Started on ${worker.branch}` : 'Started on this chat',
    })
  }
  return entries.sort((a, b) => a.at.getTime() - b.at.getTime() || a.id.localeCompare(b.id))
}

export interface ProjectStats {
  active: number
  workersRunning: number
  needsYou: number
}

export function projectStats(summaries: { open: ChatSummary[]; closed: ChatSummary[] }, records: Records, live: Pick<LiveState, 'agents'>, projectID: number): ProjectStats {
  const open = summaries.open.filter((summary) => summary.project.id === projectID)
  const workersRunning = records.agents.filter((agent) => agent.projectId === projectID && !ownsChat(agentKind(agent)) && live.agents.get(agent.id)?.isRunning).length
  return {
    active: open.filter((summary) => summary.stage !== 'finished').length,
    workersRunning,
    needsYou: open.filter((summary) => needsAttention(summary.stage)).length,
  }
}

export function projectAgents(records: Records, projectID: number): Agent[] {
  return records.agents
    .filter((agent) => agent.projectId === projectID && !agent.archivedAt)
    .sort((a, b) => {
      const owner = Number(ownsChat(agentKind(b))) - Number(ownsChat(agentKind(a)))
      return owner || b.createdAt.getTime() - a.createdAt.getTime()
    })
}

export function chatBranch(summary: ChatSummary): { branch: string; base: string | null } | null {
  const run = summary.latestRun
  if (run?.deliveryBranch) return { branch: run.deliveryBranch, base: run.baseBranch }
  const worker = summary.workers.find((agent) => agent.branch)
  if (worker?.branch) return { branch: worker.branch, base: worker.baseBranch }
  return null
}

export function isRunActive(run: Run | null): boolean {
  return run ? isActiveRun(run) : false
}

{ chatOfAgent }
