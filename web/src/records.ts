import { parse as parseYAML } from 'yaml'
import type { GrillLevel, PlanLimitGuard, PlanMode, ProjectKind } from './protocol'
import type { Replica, Row, TableDelta, Value } from './replica'

export interface Project {
  id: number
  name: string
  path: string
  host: string | null
  isOpen: boolean
  runCommand: string
  kind: ProjectKind
}

export interface Chat {
  id: number
  projectId: number
  title: string
  status: string
  closedAt: Date | null
  closeReason: string | null
  finishedAt: Date | null
  viewedAt: Date | null
  chatModel: string | null
  chatEffort: string | null
  planMode: PlanMode | null
  grillLevel: GrillLevel | null
  autoMerge: boolean
  kind: 'chat' | 'task'
  parentChatId: number | null
  machineDaemonId: string | null
  dependsOnTaskIds?: number[] | null
  lastClearedAt?: Date | null
  stoppedAt?: Date | null
  majorTaskId?: number
  isMajorTask?: boolean
  createdAt: Date
  updatedAt: Date
}

export function canClear(chat: Pick<Chat, 'kind' | 'closeReason'>): boolean {
  return chat.kind === 'chat' && chat.closeReason !== 'archived'
}

export function hasClearedHistory(chat: Pick<Chat, 'lastClearedAt'>): boolean {
  return chat.lastClearedAt != null
}

export interface Run {
  id: number
  projectId: number
  taskId: number
  workflow: string
  currentStep: string | null
  status: RunStatus
  outcome: string | null
  costUSD: number
  startedAt: Date
  endedAt: Date | null
  title: string
  workflowSnapshot: string
  engineState: string
  lastError: string | null
  deliveryBranch: string | null
  baseBranch: string | null
  mergedAt: Date | null
  pushedAt: Date | null
  linesChanged: number | null
  filesChanged: number | null
}

type RunStatus = 'pending' | 'running' | 'waitingOnYou' | 'paused' | 'interrupted' | 'queuedToMerge' | 'succeeded' | 'failed' | 'cancelled'
export type AgentKind = 'general' | 'commander' | 'pilot' | 'builder' | 'checker'

export const KIND_NAMES: Record<AgentKind, string> = { general: 'General', commander: 'Commander', pilot: 'Pilot', builder: 'Builder', checker: 'Checker' }

const KINDS: AgentKind[] = ['general', 'commander', 'pilot', 'builder', 'checker']
const LEGACY_KINDS: Record<string, AgentKind> = { lead: 'pilot', 'global-lead': 'general', global_lead: 'general' }

export function ownsChat(kind: AgentKind): boolean {
  return kind === 'general' || kind === 'commander' || kind === 'pilot'
}

function kindOf(id: string): AgentKind | undefined {
  return (KINDS as string[]).includes(id) ? id as AgentKind : LEGACY_KINDS[id]
}

export interface Agent {
  id: number
  projectId: number
  runId: number | null
  taskId: number | null
  runStepId: number | null
  role: string
  name: string
  branch: string | null
  baseBranch: string | null
  status: string
  model: string
  task: string
  permissionMode: PermissionMode | null
  archivedAt: Date | null
  createdAt: Date
}

type PermissionMode = 'supervised' | 'auto_accept_edits' | 'auto' | 'full_access'

export interface ChatMessage {
  id: number
  projectId: number
  taskId: number
  kind: string
  text: string
  title: string | null
  status: string | null
  runId: number | null
  createdAt: Date
  permissionRequestId: number | null
  permissionStatus: string | null
  capability: string | null
  clearedAt?: Date | null
}

interface HumanQuestion {
  question: string
  options: string[]
}

export interface ChatRequest {
  id: number
  projectId: number
  taskId: number | null
  runId: number | null
  agentId: number | null
  kind: string
  title: string
  body: string
  status: string
  response: string | null
  questions: HumanQuestion[]
  createdAt: Date
  resolvedAt: Date | null
}

export interface RunStep {
  id: number
  runId: number
  stepId: string
  iteration: number
  status: string
  outcome: string | null
  output: string | null
  costUSD: number
  startedAt: Date
  endedAt: Date | null
}

type StepKind = 'plan' | 'build' | 'checks' | 'gates' | 'check' | 'approve' | 'merge'

export interface PipelineStep {
  id: string
  kind: StepKind
  title: string
  agent?: AgentKind
}

interface PipelineChecker {
  name: string
  role: string
  model?: string
}

export interface Pipeline {
  steps: PipelineStep[]
}

export interface RunHold {
  reason: string
  stepId: string
  requestId?: number
  runStepId?: number
  message: string
  planLimit?: PlanLimitGuard
}

function date(value: Value | undefined): Date | null {
  if (value === null || value === undefined) return null
  if (typeof value === 'number') return new Date(value * 1000)
  const text = String(value)
  const iso = /^\d{4}-\d{2}-\d{2} /.test(text) ? text.replace(' ', 'T') + (/[zZ]|[+-]\d\d:?\d\d$/.test(text) ? '' : 'Z') : text
  const parsed = new Date(iso)
  return Number.isNaN(parsed.getTime()) ? null : parsed
}

function text(value: Value | undefined): string {
  if (value === null || value === undefined) return ''
  return typeof value === 'string' ? value : String(value)
}

function optionalText(value: Value | undefined): string | null {
  return value === null || value === undefined ? null : text(value)
}

function num(value: Value | undefined): number {
  return typeof value === 'number' ? value : Number(value ?? 0) || 0
}

function optionalNum(value: Value | undefined): number | null {
  return value === null || value === undefined ? null : num(value)
}

function json<T>(value: Value | undefined, fallback: T): T {
  if (typeof value !== 'string' || value === '') return fallback
  try {
    return JSON.parse(value) as T
  } catch {
    return fallback
  }
}

function toProject(row: Row): Project {
  const settings = json<{ runCommand?: string }>(row.settings, {})
  return {
    id: row.rowid, name: text(row.name), path: text(row.path), host: optionalText(row.host),
    isOpen: num(row.isOpen) === 1, runCommand: settings.runCommand ?? '', kind: optionalText(row.kind) === 'global' ? 'global' : 'project',
  }
}

function planModeOf(value: Value | undefined): PlanMode | null {
  const mode = optionalText(value)
  return mode === 'spec' || mode === 'vibe' || mode === 'auto' ? mode : null
}

function grillLevelOf(value: Value | undefined): GrillLevel | null {
  const level = optionalText(value)
  return level === 'low' || level === 'default' || level === 'high' ? level : null
}

function taskIds(value: Value | undefined): number[] | null {
  const ids = json<unknown>(value, null)
  if (!Array.isArray(ids)) return null
  const numbers = ids.filter((id): id is number => typeof id === 'number')
  return numbers.length > 0 ? numbers : null
}

function toChat(row: Row): Chat {
  return {
    id: row.rowid, projectId: num(row.projectId), title: text(row.title), status: text(row.status),
    closedAt: date(row.closedAt), closeReason: optionalText(row.closeReason), finishedAt: date(row.finishedAt), viewedAt: date(row.viewedAt),
    chatModel: optionalText(row.chatModel), chatEffort: optionalText(row.chatEffort),
    planMode: planModeOf(row.planMode), grillLevel: grillLevelOf(row.grillLevel), autoMerge: num(row.autoMerge) === 1,
    kind: optionalText(row.kind) === 'task' ? 'task' : 'chat', parentChatId: optionalNum(row.parentChatId), machineDaemonId: optionalText(row.machineDaemonId), dependsOnTaskIds: taskIds(row.dependsOnTaskIds), lastClearedAt: date(row.lastClearedAt), stoppedAt: date(row.stoppedAt),
    majorTaskId: optionalNum(row.majorTaskId) ?? undefined, isMajorTask: num(row.isMajorTask) === 1 || undefined,
    createdAt: date(row.createdAt) ?? new Date(0), updatedAt: date(row.updatedAt) ?? new Date(0),
  }
}

function toRun(row: Row): Run {
  return {
    id: row.rowid, projectId: num(row.projectId), taskId: num(row.taskId), workflow: text(row.workflow), currentStep: optionalText(row.currentStep),
    status: text(row.status) as RunStatus, outcome: optionalText(row.outcome), costUSD: num(row.costUSD),
    startedAt: date(row.startedAt) ?? new Date(0), endedAt: date(row.endedAt), title: text(row.title),
    workflowSnapshot: text(row.workflowSnapshot), engineState: text(row.engineState) || '{}', lastError: optionalText(row.lastError),
    deliveryBranch: optionalText(row.deliveryBranch), baseBranch: optionalText(row.baseBranch),
    mergedAt: date(row.mergedAt), pushedAt: date(row.pushedAt), linesChanged: optionalNum(row.linesChanged), filesChanged: optionalNum(row.filesChanged),
  }
}

function toAgent(row: Row): Agent {
  return {
    id: row.rowid, projectId: num(row.projectId), runId: optionalNum(row.runId), taskId: optionalNum(row.taskId), runStepId: optionalNum(row.runStepId),
    role: text(row.role), name: text(row.name), branch: optionalText(row.branch), baseBranch: optionalText(row.baseBranch),
    status: text(row.status), model: text(row.model), task: text(row.task), permissionMode: optionalText(row.permissionMode) as PermissionMode | null,
    archivedAt: date(row.archivedAt), createdAt: date(row.createdAt) ?? new Date(0),
  }
}

function messageKind(kind: string): string {
  return kind === 'lead' ? 'agent' : kind
}

export function toChatMessage(row: Row): ChatMessage {
  return {
    id: row.rowid, projectId: num(row.projectId), taskId: num(row.taskId), kind: messageKind(text(row.kind)), text: text(row.text),
    title: optionalText(row.title), status: optionalText(row.status), runId: optionalNum(row.runId),
    createdAt: date(row.createdAt) ?? new Date(0), permissionRequestId: optionalNum(row.permissionRequestId),
    permissionStatus: optionalText(row.permissionStatus), capability: optionalText(row.capability), clearedAt: date(row.clearedAt),
  }
}

function toChatRequest(row: Row): ChatRequest {
  const questions = json<Array<{ question: string; options?: string[] }>>(row.questions, [])
  return {
    id: row.rowid, projectId: num(row.projectId), taskId: optionalNum(row.taskId), runId: optionalNum(row.runId), agentId: optionalNum(row.agentId),
    kind: text(row.kind), title: text(row.title), body: text(row.body), status: text(row.status), response: optionalText(row.response),
    questions: questions.map((question) => ({ question: question.question, options: question.options ?? [] })),
    createdAt: date(row.createdAt) ?? new Date(0), resolvedAt: date(row.resolvedAt),
  }
}

function toRunStep(row: Row): RunStep {
  return {
    id: row.rowid, runId: num(row.runId), stepId: text(row.stepId), iteration: num(row.iteration) || 1, status: text(row.status),
    outcome: optionalText(row.outcome), output: optionalText(row.output), costUSD: num(row.costUSD),
    startedAt: date(row.startedAt) ?? new Date(0), endedAt: date(row.endedAt),
  }
}

function toUsage(row: Row): UsageEntry {
  return {
    runId: optionalNum(row.runId), agentId: optionalNum(row.agentId), costUSD: num(row.costUSD), recordedAt: date(row.recordedAt),
  }
}

export function agentKind(agent: Pick<Agent, 'role'>): AgentKind {
  return kindOf(agent.role) ?? guessKind(agent.role)
}

export function guessKind(role: string): AgentKind {
  const lower = role.toLowerCase()
  if (lower.includes('commander')) return 'commander'
  if (['pilot', 'lead', 'manager'].some((word) => lower.includes(word))) return 'pilot'
  if (['review', 'check', 'qa', 'test', 'audit'].some((word) => lower.includes(word))) return 'checker'
  return 'builder'
}

export const PIPELINE_MAX_ROUNDS = 3

const MAX_LEGACY_CACHE = 512
const MAX_ENGINE_STATE_CACHE = 4096
const legacyCache = new Map<string, Pipeline | null>()
const engineStateCache = new Map<string, { hold: RunHold | null; pipeline: Pipeline }>()
const DEFAULT_PIPELINE = deliveryPipeline([])
const EMPTY_ENGINE_STATE = { hold: null, pipeline: DEFAULT_PIPELINE }

function parseEngineState(raw: string): { hold: RunHold | null; pipeline: Pipeline } {
  if (!raw || raw === '{}') return EMPTY_ENGINE_STATE
  const cached = engineStateCache.get(raw)
  if (cached) return cached
  let hold: RunHold | null = null
  let pipeline = DEFAULT_PIPELINE
  try {
    const state = JSON.parse(raw) as { hold?: RunHold; crew?: { checkers?: PipelineChecker[] } }
    hold = state.hold ?? null
    const checkers = (state.crew?.checkers ?? []).filter((checker) => typeof checker?.name === 'string')
    if (checkers.length > 0) pipeline = deliveryPipeline(checkers)
  } catch {
    // malformed engine state falls back to empty hold + default pipeline
  }
  const entry = { hold, pipeline }
  if (engineStateCache.size >= MAX_ENGINE_STATE_CACHE) {
    const oldest = engineStateCache.keys().next().value
    if (oldest !== undefined) engineStateCache.delete(oldest)
  }
  engineStateCache.set(raw, entry)
  return entry
}

export function runPipeline(run: Pick<Run, 'workflowSnapshot' | 'engineState'>): Pipeline {
  return (run.workflowSnapshot ? cachedLegacyPipeline(run.workflowSnapshot) : null) ?? parseEngineState(run.engineState).pipeline
}

function cachedLegacyPipeline(snapshot: string): Pipeline | null {
  if (legacyCache.has(snapshot)) return legacyCache.get(snapshot) ?? null
  const parsed = legacyPipeline(snapshot)
  if (legacyCache.size >= MAX_LEGACY_CACHE) {
    const oldest = legacyCache.keys().next().value
    if (oldest !== undefined) legacyCache.delete(oldest)
  }
  legacyCache.set(snapshot, parsed)
  return parsed
}

function deliveryPipeline(checkers: PipelineChecker[]): Pipeline {
  return {
    steps: [
      { id: 'plan', kind: 'plan', title: 'Plan & split the task', agent: 'pilot' },
      { id: 'build', kind: 'build', title: 'Build the plan', agent: 'builder' },
      { id: 'checks', kind: 'checks', title: 'Checks' },
      { id: 'gates', kind: 'gates', title: 'Gates' },
      ...checkers.map((checker): PipelineStep => ({ id: `check:${checker.name}`, kind: 'check', title: checker.name, agent: 'checker' })),
      { id: 'approve', kind: 'approve', title: 'You approve' },
      { id: 'merge', kind: 'merge', title: 'Merge' },
    ],
  }
}

function legacyPipeline(snapshot: string): Pipeline | null {
  try {
    const parsed = parseYAML(snapshot) as { steps?: Array<Record<string, unknown>> } | null
    if (!parsed || !Array.isArray(parsed.steps)) return null
    let built = false
    const steps: PipelineStep[] = []
    for (const step of parsed.steps) {
      const named = typeof step.agent === 'string' ? step.agent.trim() : typeof step.role === 'string' ? step.role : ''
      const agent = named ? kindOf(named) : undefined
      let kind = legacyKind(String(step.type ?? 'agent'), agent)
      if (!kind) continue
      if (kind === 'plan' && built) kind = 'check'
      if (kind === 'build') built = true
      const id = String(step.id ?? '')
      steps.push({ id, kind, title: typeof step.title === 'string' ? step.title : id, agent: agent ?? (kind === 'check' ? 'checker' : undefined) })
    }
    return { steps: [...steps, { id: 'end', kind: 'merge', title: 'Merge' }] }
  } catch {
    return null
  }
}

function legacyKind(type: string, agent: AgentKind | undefined): StepKind | null {
  if (type === 'spawn') return 'build'
  if (type === 'approval') return 'approve'
  if (type === 'check') return 'checks'
  if (type === 'gates') return 'gates'
  if (type !== 'agent') return null
  if (agent === 'pilot') return 'plan'
  if (agent === 'builder') return 'build'
  return 'check'
}

const HOLD_STATUSES = new Set<string>(['waitingOnYou', 'running', 'paused', 'pending', 'interrupted'])

export function runHold(run: Pick<Run, 'engineState' | 'status'>): RunHold | null {
  if (!HOLD_STATUSES.has(run.status)) return null
  return parseEngineState(run.engineState).hold
}

export function isActiveRun(run: Pick<Run, 'status'>): boolean {
  return ['pending', 'running', 'waitingOnYou', 'paused', 'interrupted', 'queuedToMerge'].includes(run.status)
}

export interface ReviewPin {
  id: number
  runId: number
  file: string
  startLine: number
  title: string
  status: string
  category: string | null
}

export interface Evidence {
  id: number
  runId: number
  kind: string
  title: string
}

export interface UsageEntry {
  runId: number | null
  agentId: number | null
  costUSD: number
  recordedAt: Date | null
}

function toPin(row: Row): ReviewPin {
  return {
    id: row.rowid, runId: num(row.runId), file: text(row.file), startLine: num(row.startLine), title: text(row.title), status: text(row.status),
    category: optionalText(row.category),
  }
}

function toEvidence(row: Row): Evidence {
  return { id: row.rowid, runId: num(row.runId), kind: text(row.kind), title: text(row.title) }
}

export interface Records {
  pins: ReviewPin[]
  evidence: Evidence[]
  projects: Project[]
  chats: Chat[]
  runs: Run[]
  agents: Agent[]
  messages: ChatMessage[]
  requests: ChatRequest[]
  steps: RunStep[]
  usage: UsageEntry[]
}

export interface ChatMessageStats {
  count: number
  lastNonUserAt: Date | null
  openProposals: number
  pendingPermissions: number
  unansweredPermissions: number
}

export interface RecordIndexes {
  chatById: Map<number, Chat>
  runById: Map<number, Run>
  agentById: Map<number, Agent>
  messagesByTask: Map<number, ChatMessage[]>
  messageStatsByTask: Map<number, ChatMessageStats>
  requestsByTask: Map<number, ChatRequest[]>
  runsByTask: Map<number, Run[]>
  stepsByRun: Map<number, RunStep[]>
  agentsByRun: Map<number, Agent[]>
  childTasksByParent: Map<number, Chat[]>
  ownerByTask: Map<number, Agent>
}

interface TableCache<T> {
  byId: Map<number, T>
  indexById: Map<number, number>
  list: T[]
}

interface ReplicaRecordsCache {
  version: number
  snapshotVersion: number
  pins: TableCache<ReviewPin>
  evidence: TableCache<Evidence>
  projects: TableCache<Project>
  chats: TableCache<Chat>
  runs: TableCache<Run>
  agents: TableCache<Agent>
  messages: TableCache<ChatMessage>
  requests: TableCache<ChatRequest>
  steps: TableCache<RunStep>
  usage: TableCache<UsageEntry>
  indexes: RecordIndexes
  records: Records
}

const replicaCache = new WeakMap<Replica, ReplicaRecordsCache>()
const indexesCache = new WeakMap<Records, RecordIndexes>()

function buildTableCache<T>(replica: Replica, tableName: string, decode: (row: Row) => T, include?: (value: T) => boolean): TableCache<T> {
  const byId = new Map<number, T>()
  const indexById = new Map<number, number>()
  const list: T[] = []
  const table = replica.tables.get(tableName)
  if (table) {
    for (const [rowid, row] of table) {
      const value = decode(row)
      if (include && !include(value)) continue
      byId.set(rowid, value)
      indexById.set(rowid, list.length)
      list.push(value)
    }
  }
  return { byId, indexById, list }
}

function updateTableCache<T>(
  cache: TableCache<T>,
  replica: Replica,
  tableName: string,
  rowIDs: Set<number>,
  decode: (row: Row) => T,
  include?: (value: T) => boolean,
): { next: TableCache<T>; removed: T[]; added: T[] } {
  const table = replica.tables.get(tableName)
  const byId = cache.byId
  const indexById = cache.indexById
  const removed: T[] = []
  const added: T[] = []
  let list: T[] | null = null
  let needsRebuild = false

  for (const rowID of rowIDs) {
    const prev = byId.get(rowID)
    const raw = table?.get(rowID)
    const nextValue = raw ? decode(raw) : undefined
    const keep = nextValue !== undefined && (!include || include(nextValue))

    if (!keep) {
      if (prev !== undefined) {
        removed.push(prev)
        byId.delete(rowID)
        needsRebuild = true
      }
      continue
    }

    if (prev !== undefined) {
      removed.push(prev)
      added.push(nextValue)
      byId.set(rowID, nextValue)
      if (!needsRebuild) {
        list ??= cache.list.slice()
        const idx = indexById.get(rowID)
        if (idx !== undefined) list[idx] = nextValue
        else needsRebuild = true
      }
    } else {
      added.push(nextValue)
      byId.set(rowID, nextValue)
      if (!needsRebuild) {
        list ??= cache.list.slice()
        indexById.set(rowID, list.length)
        list.push(nextValue)
      }
    }
  }

  if (needsRebuild) {
    const rebuilt: T[] = []
    indexById.clear()
    for (const [id, item] of byId) {
      indexById.set(id, rebuilt.length)
      rebuilt.push(item)
    }
    return { next: { byId, indexById, list: rebuilt }, removed, added }
  }

  return { next: { byId, indexById, list: list ?? cache.list }, removed, added }
}

function pushGrouped<K, V>(map: Map<K, V[]>, key: K, value: V): void {
  const existing = map.get(key)
  if (existing) existing.push(value)
  else map.set(key, [value])
}

export function isUnansweredPermission(message: ChatMessage): boolean {
  return message.kind === 'permission' && (message.permissionStatus ?? 'pending') === 'pending'
}

function computeMessageStats(messages: ChatMessage[]): ChatMessageStats {
  let lastNonUserAt: Date | null = null
  let openProposals = 0
  let pendingPermissions = 0
  let unansweredPermissions = 0
  for (const message of messages) {
    if (message.kind !== 'user' && (!lastNonUserAt || message.createdAt > lastNonUserAt)) lastNonUserAt = message.createdAt
    if (message.kind === 'proposal' && message.status === 'open') openProposals++
    if (message.kind === 'permission' && message.permissionStatus === 'pending') pendingPermissions++
    if (isUnansweredPermission(message)) unansweredPermissions++
  }
  return { count: messages.length, lastNonUserAt, openProposals, pendingPermissions, unansweredPermissions }
}

function buildChatIndexes(chats: Chat[]) {
  const chatById = new Map<number, Chat>()
  const childTasksByParent = new Map<number, Chat[]>()
  for (const chat of chats) {
    chatById.set(chat.id, chat)
    if (chat.kind === 'task' && chat.parentChatId !== null && !chat.closedAt && !chat.closeReason) {
      pushGrouped(childTasksByParent, chat.parentChatId, chat)
    }
  }
  return { chatById, childTasksByParent }
}

function buildRunIndexes(runs: Run[]) {
  const runById = new Map<number, Run>()
  const runsByTask = new Map<number, Run[]>()
  for (const run of runs) {
    runById.set(run.id, run)
    pushGrouped(runsByTask, run.taskId, run)
  }
  return { runById, runsByTask }
}

function buildAgentIndexes(agents: Agent[]) {
  const agentById = new Map<number, Agent>()
  const agentsByRun = new Map<number, Agent[]>()
  const ownerByTask = new Map<number, Agent>()
  for (const agent of agents) {
    agentById.set(agent.id, agent)
    if (agent.runId !== null) pushGrouped(agentsByRun, agent.runId, agent)
    if (agent.taskId !== null) {
      const current = ownerByTask.get(agent.taskId)
      if (!current || agent.id < current.id) ownerByTask.set(agent.taskId, agent)
    }
  }
  return { agentById, agentsByRun, ownerByTask }
}

function buildMessageIndexes(messages: ChatMessage[]) {
  const messagesByTask = new Map<number, ChatMessage[]>()
  const messageStatsByTask = new Map<number, ChatMessageStats>()
  for (const message of messages) {
    pushGrouped(messagesByTask, message.taskId, message)
    let stats = messageStatsByTask.get(message.taskId)
    if (!stats) {
      stats = { count: 0, lastNonUserAt: null, openProposals: 0, pendingPermissions: 0, unansweredPermissions: 0 }
      messageStatsByTask.set(message.taskId, stats)
    }
    stats.count++
    if (message.kind !== 'user' && (!stats.lastNonUserAt || message.createdAt > stats.lastNonUserAt)) {
      stats.lastNonUserAt = message.createdAt
    }
    if (message.kind === 'proposal' && message.status === 'open') stats.openProposals++
    if (message.kind === 'permission' && message.permissionStatus === 'pending') stats.pendingPermissions++
    if (isUnansweredPermission(message)) stats.unansweredPermissions++
  }
  return { messagesByTask, messageStatsByTask }
}

function buildRequestIndexes(requests: ChatRequest[]) {
  const requestsByTask = new Map<number, ChatRequest[]>()
  for (const request of requests) {
    if (request.taskId !== null) pushGrouped(requestsByTask, request.taskId, request)
  }
  return requestsByTask
}

function buildStepIndexes(steps: RunStep[]) {
  const stepsByRun = new Map<number, RunStep[]>()
  for (const step of steps) pushGrouped(stepsByRun, step.runId, step)
  return stepsByRun
}

function buildIndexes(records: Records): RecordIndexes {
  const { chatById, childTasksByParent } = buildChatIndexes(records.chats ?? [])
  const { runById, runsByTask } = buildRunIndexes(records.runs ?? [])
  const { agentById, agentsByRun, ownerByTask } = buildAgentIndexes(records.agents ?? [])
  const { messagesByTask, messageStatsByTask } = buildMessageIndexes(records.messages ?? [])
  const requestsByTask = buildRequestIndexes(records.requests ?? [])
  const stepsByRun = buildStepIndexes(records.steps ?? [])
  return {
    chatById, runById, agentById, messagesByTask, messageStatsByTask,
    requestsByTask, runsByTask, stepsByRun, agentsByRun, childTasksByParent, ownerByTask,
  }
}

export function recordIndexes(records: Records): RecordIndexes {
  let indexes = indexesCache.get(records)
  if (!indexes) {
    indexes = buildIndexes(records)
    indexesCache.set(records, indexes)
  }
  return indexes
}

export function withFilteredAgents(records: Records, filter: (agent: Agent) => boolean): Records {
  const prevIndexes = recordIndexes(records)
  const filtered = records.agents.filter(filter)
  if (filtered.length === records.agents.length) return records
  const next: Records = { ...records, agents: filtered }
  const { agentById, agentsByRun, ownerByTask } = buildAgentIndexes(filtered)
  indexesCache.set(next, { ...prevIndexes, agentById, agentsByRun, ownerByTask })
  return next
}

function updateMessagesByTask(
  prevMap: Map<number, ChatMessage[]>,
  prevStats: Map<number, ChatMessageStats>,
  removed: ChatMessage[],
  added: ChatMessage[],
): { messagesByTask: Map<number, ChatMessage[]>; messageStatsByTask: Map<number, ChatMessageStats> } {
  const touchedTasks = new Set<number>()
  for (const msg of removed) touchedTasks.add(msg.taskId)
  for (const msg of added) touchedTasks.add(msg.taskId)
  if (touchedTasks.size === 0) return { messagesByTask: prevMap, messageStatsByTask: prevStats }

  const messagesByTask = new Map(prevMap)
  const messageStatsByTask = new Map(prevStats)

  if (removed.length === 0) {
    for (const msg of added) {
      const existing = messagesByTask.get(msg.taskId)
      const nextList = existing ? [...existing, msg] : [msg]
      messagesByTask.set(msg.taskId, nextList)
      const prev = messageStatsByTask.get(msg.taskId)
      const lastNonUserAt = msg.kind !== 'user' && (!prev?.lastNonUserAt || msg.createdAt > prev.lastNonUserAt)
        ? msg.createdAt
        : prev?.lastNonUserAt ?? null
      messageStatsByTask.set(msg.taskId, {
        count: (prev?.count ?? 0) + 1,
        lastNonUserAt,
        openProposals: (prev?.openProposals ?? 0) + (msg.kind === 'proposal' && msg.status === 'open' ? 1 : 0),
        pendingPermissions: (prev?.pendingPermissions ?? 0) + (msg.kind === 'permission' && msg.permissionStatus === 'pending' ? 1 : 0),
        unansweredPermissions: (prev?.unansweredPermissions ?? 0) + (isUnansweredPermission(msg) ? 1 : 0),
      })
    }
    return { messagesByTask, messageStatsByTask }
  }

  const removedIds = new Set(removed.map((msg) => msg.id))
  const addedByTask = new Map<number, ChatMessage[]>()
  for (const msg of added) pushGrouped(addedByTask, msg.taskId, msg)

  for (const taskId of touchedTasks) {
    const base = (messagesByTask.get(taskId) ?? []).filter((msg) => !removedIds.has(msg.id))
    const incoming = addedByTask.get(taskId)
    if (incoming) base.push(...incoming)
    if (base.length === 0) {
      messagesByTask.delete(taskId)
      messageStatsByTask.delete(taskId)
    } else {
      messagesByTask.set(taskId, base)
      messageStatsByTask.set(taskId, computeMessageStats(base))
    }
  }
  return { messagesByTask, messageStatsByTask }
}

function groupDeltas(deltas: TableDelta[]): Map<string, Set<number>> {
  const byTable = new Map<string, Set<number>>()
  for (const delta of deltas) {
    let ids = byTable.get(delta.table)
    if (!ids) {
      ids = new Set()
      byTable.set(delta.table, ids)
    }
    ids.add(delta.rowID)
  }
  return byTable
}

export function readRecords(replica: Replica): Records {
  const cached = replicaCache.get(replica)
  if (cached && cached.version === replica.version && cached.snapshotVersion === replica.snapshotVersion) {
    return cached.records
  }

  const deltas = cached ? replica.deltasSince(cached.version, cached.snapshotVersion) : null
  if (cached && deltas !== null) {
    if (deltas.length === 0) {
      cached.version = replica.version
      return cached.records
    }
    const byTable = groupDeltas(deltas)
    let { pins, evidence, projects, chats, runs, agents, messages, requests, steps, usage, indexes } = cached
    let nextIndexes = indexes

    const pinIds = byTable.get('pin')
    if (pinIds) pins = updateTableCache(pins, replica, 'pin', pinIds, toPin).next

    const evidenceIds = byTable.get('evidence')
    if (evidenceIds) evidence = updateTableCache(evidence, replica, 'evidence', evidenceIds, toEvidence).next

    const projectIds = byTable.get('project')
    if (projectIds) projects = updateTableCache(projects, replica, 'project', projectIds, toProject).next

    const chatIds = byTable.get('task')
    if (chatIds) {
      chats = updateTableCache(chats, replica, 'task', chatIds, toChat).next
      const { chatById, childTasksByParent } = buildChatIndexes(chats.list)
      nextIndexes = { ...nextIndexes, chatById, childTasksByParent }
    }

    const runIds = byTable.get('run')
    if (runIds) {
      runs = updateTableCache(runs, replica, 'run', runIds, toRun).next
      const { runById, runsByTask } = buildRunIndexes(runs.list)
      nextIndexes = { ...nextIndexes, runById, runsByTask }
    }

    const agentIds = byTable.get('agent')
    if (agentIds) {
      agents = updateTableCache(agents, replica, 'agent', agentIds, toAgent).next
      const { agentById, agentsByRun, ownerByTask } = buildAgentIndexes(agents.list)
      nextIndexes = { ...nextIndexes, agentById, agentsByRun, ownerByTask }
    }

    const messageIds = byTable.get('chatMessage')
    if (messageIds) {
      const updated = updateTableCache(messages, replica, 'chatMessage', messageIds, toChatMessage, (message) => !message.clearedAt)
      messages = updated.next
      const msgIdx = updateMessagesByTask(nextIndexes.messagesByTask, nextIndexes.messageStatsByTask, updated.removed, updated.added)
      nextIndexes = { ...nextIndexes, ...msgIdx }
    }

    const requestIds = byTable.get('chatRequest')
    if (requestIds) {
      requests = updateTableCache(requests, replica, 'chatRequest', requestIds, toChatRequest).next
      nextIndexes = { ...nextIndexes, requestsByTask: buildRequestIndexes(requests.list) }
    }

    const stepIds = byTable.get('runStep')
    if (stepIds) {
      steps = updateTableCache(steps, replica, 'runStep', stepIds, toRunStep).next
      nextIndexes = { ...nextIndexes, stepsByRun: buildStepIndexes(steps.list) }
    }

    const usageIds = byTable.get('usage')
    if (usageIds) usage = updateTableCache(usage, replica, 'usage', usageIds, toUsage).next

    const records: Records = {
      pins: pins.list, evidence: evidence.list, projects: projects.list, chats: chats.list, runs: runs.list,
      agents: agents.list, messages: messages.list, requests: requests.list, steps: steps.list, usage: usage.list,
    }
    indexesCache.set(records, nextIndexes)
    replicaCache.set(replica, {
      version: replica.version, snapshotVersion: replica.snapshotVersion,
      pins, evidence, projects, chats, runs, agents, messages, requests, steps, usage, indexes: nextIndexes, records,
    })
    return records
  }

  const pins = buildTableCache(replica, 'pin', toPin)
  const evidence = buildTableCache(replica, 'evidence', toEvidence)
  const projects = buildTableCache(replica, 'project', toProject)
  const chats = buildTableCache(replica, 'task', toChat)
  const runs = buildTableCache(replica, 'run', toRun)
  const agents = buildTableCache(replica, 'agent', toAgent)
  const messages = buildTableCache(replica, 'chatMessage', toChatMessage, (message) => !message.clearedAt)
  const requests = buildTableCache(replica, 'chatRequest', toChatRequest)
  const steps = buildTableCache(replica, 'runStep', toRunStep)
  const usage = buildTableCache(replica, 'usage', toUsage)

  const records: Records = {
    pins: pins.list, evidence: evidence.list, projects: projects.list, chats: chats.list, runs: runs.list,
    agents: agents.list, messages: messages.list, requests: requests.list, steps: steps.list, usage: usage.list,
  }
  const indexes = buildIndexes(records)
  indexesCache.set(records, indexes)
  replicaCache.set(replica, {
    version: replica.version, snapshotVersion: replica.snapshotVersion,
    pins, evidence, projects, chats, runs, agents, messages, requests, steps, usage, indexes, records,
  })
  return records
}
