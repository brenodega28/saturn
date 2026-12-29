import { parse as parseYAML } from 'yaml'
import type { GrillLevel, PlanLimitGuard, PlanMode, ProjectKind } from './protocol'
import type { Replica, Row, Value } from './replica'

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

const legacyCache = new Map<string, Pipeline | null>()

export function runPipeline(run: Pick<Run, 'workflowSnapshot' | 'engineState'>): Pipeline {
  return (run.workflowSnapshot ? cachedLegacyPipeline(run.workflowSnapshot) : null) ?? deliveryPipeline(runCrew(run.engineState))
}

function cachedLegacyPipeline(snapshot: string): Pipeline | null {
  if (!legacyCache.has(snapshot)) legacyCache.set(snapshot, legacyPipeline(snapshot))
  return legacyCache.get(snapshot) ?? null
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

function runCrew(engineState: string): PipelineChecker[] {
  try {
    const state = JSON.parse(engineState) as { crew?: { checkers?: PipelineChecker[] } }
    return (state.crew?.checkers ?? []).filter((checker) => typeof checker?.name === 'string')
  } catch {
    return []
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

export function runHold(run: Pick<Run, 'engineState' | 'status'>): RunHold | null {
  if (!['waitingOnYou', 'running', 'paused', 'pending', 'interrupted'].includes(run.status)) return null
  try {
    const state = JSON.parse(run.engineState) as { hold?: RunHold }
    return state.hold ?? null
  } catch {
    return null
  }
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
  usage: Array<{ runId: number | null; agentId: number | null; costUSD: number; recordedAt: Date | null }>
}

export function readRecords(replica: Replica): Records {
  return {
    pins: replica.rows('pin').map(toPin),
    evidence: replica.rows('evidence').map(toEvidence),
    projects: replica.rows('project').map(toProject),
    chats: replica.rows('task').map(toChat),
    runs: replica.rows('run').map(toRun),
    agents: replica.rows('agent').map(toAgent),
    messages: replica.rows('chatMessage').map(toChatMessage).filter((message) => !message.clearedAt),
    requests: replica.rows('chatRequest').map(toChatRequest),
    steps: replica.rows('runStep').map(toRunStep),
    usage: replica.rows('usage').map((row) => ({
      runId: optionalNum(row.runId), agentId: optionalNum(row.agentId), costUSD: num(row.costUSD), recordedAt: date(row.recordedAt),
    })),
  }
}
