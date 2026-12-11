export const PROTOCOL_VERSION = 1

export type UUID = string
export type Base64 = string
export type ISODate = string

export type DBValue = null | { i: number } | { r: number } | { t: string } | { b: Base64 }

export type ChangeOperation = 'upsert' | 'delete'

export interface RowChange {
  seq: number
  table: string
  op: ChangeOperation
  rowID: number
  row?: Record<string, DBValue>
}

export interface DaemonIdentity {
  id: UUID
  name: string
  protocolVersion: number
}

export interface Hello {
  clientID: UUID
  protocolVersion: number
  daemonID?: UUID
  lastSeq?: number
}

export interface Welcome {
  daemon: DaemonIdentity
  protocolVersion: number
  buildVersion: string
}

export type RefusalCode = 'daemonTooOld' | 'clientTooOld' | 'badRequest'

export interface Refusal {
  code: RefusalCode
  message: string
  daemonProtocolVersion: number
}

export type FileKind = 'transcript' | 'evidence' | 'specDraft' | 'attachment' | 'agentFile'

export interface FileRequest {
  requestID: UUID
  kind: FileKind
  id: string
  offset: number
  follow: boolean
}

export interface FileChunk {
  requestID: UUID
  offset: number
  data: Base64
  end: boolean
  error?: string
  caughtUp: boolean
}

export interface CommandEnvelope {
  id: UUID
  name: string
  args: Base64
}

export const RERUN_ONBOARDING = 'chat.rerunOnboarding'

export const CLEAR_CHAT = 'chat.clear'
export const CLEARED_HISTORY = 'chat.clearedHistory'

export interface ClearChatArgs { chatID: number }
export interface ClearedHistoryArgs { chatID: number }

export interface ClearedMessageWire {
  id?: number
  projectId: number
  taskId: number
  kind: string
  text: string
  title?: string | null
  createdAt: ISODate
  clearedAt?: ISODate | null
}

export interface ClearedSectionWire {
  clearedAt: ISODate
  messages: ClearedMessageWire[]
}

export interface ClearedHistoryReply { sections: ClearedSectionWire[] }

export const CHAT_ACTIVITY = 'chat.activity'

export interface ChatActivityArgs { chatID: number }

export type ActivityKind = 'edited' | 'ranTests' | 'ranE2ETests' | 'builtApp' | 'tookScreenshots' | 'checkedScreenshots'
  | 'ranCommands' | 'read' | 'searched' | 'fetchedWeb' | 'other'

export interface ActivityAction {
  kind: ActivityKind
  key: string
  label: string
  count: number
  files?: string[]
  name?: string
}

export interface ActivityToolCall {
  id: string
  name: string
  target: string
  isError: boolean
  isFinished: boolean
  actionKeys: string[]
}

export interface TaskActivityLineWire {
  id: string
  agentId: number
  agentName: string
  role: string
  startedAt: ISODate
  updatedAt: ISODate
  isRunning: boolean
  failureCount: number
  actions: ActivityAction[]
  tools: ActivityToolCall[]
}

export interface TaskActivityLine extends Omit<TaskActivityLineWire, 'startedAt' | 'updatedAt'> {
  startedAt: Date
  updatedAt: Date
}

export function decodeActivityLine(wire: TaskActivityLineWire): TaskActivityLine {
  return { ...wire, startedAt: new Date(wire.startedAt), updatedAt: new Date(wire.updatedAt) }
}

export const RERATE_REPO = 'chat.rerateRepo'
export const START_FIX_CHATS = 'chat.startFixChats'
export const REPO_RATING = 'chat.repoRating'

export interface RerateRepoArgs { chatID: number }
export interface StartFixChatsArgs { ratingID: number; fixIDs: string[] }
export interface RepoRatingArgs { ratingID: number }

export interface RepoRatingCategory {
  id: string
  name: string
  points: number
  max: number
}

export interface RepoRatingFix {
  id: string
  title: string
  detail: string
  category: string
  points: number
  effort: string
  where: string
}

export interface RepoRatingPayload {
  ratingId: number
  score: number
  band: string
  previous: { score: number; createdAt: ISODate } | null
  branch: string
  commit: string
  createdAt: ISODate
  durationSeconds: number
  summary: string
  categories: RepoRatingCategory[]
  fixes: RepoRatingFix[]
  started: Record<string, number>
}

export interface RepoRatingDetail extends Omit<RepoRatingPayload, 'fixes'> {
  report: string
  fixes: Array<RepoRatingFix & { prompt: string }>
}

export const FLEET_REGISTER = 'fleet.register'
export const FLEET_UNREGISTER = 'fleet.unregister'
export const FLEET_LIST = 'fleet.list'

export const UNAUTHORIZED_CLOSE = 4401
export const UNKNOWN_MACHINE_CLOSE = 4404
export const UNREACHABLE_CLOSE = 4502
export const CREATE_TASK_FROM_SPEC = 'chat.createTaskFromSpec'
export const TASK_SUMMARIES = 'chat.taskSummaries'
export const MESSAGE_TASK = 'chat.messageTask'

export const REMOTE_DEVICE_DENIED_COMMANDS = [CREATE_TASK_FROM_SPEC, MESSAGE_TASK, FLEET_REGISTER, FLEET_UNREGISTER, FLEET_LIST]

export const MACHINE_DETAIL = 'machine.detail'
export const MACHINE_RUN_DIAGNOSTICS = 'machine.runDiagnostics'
export const MACHINE_DIAGNOSTICS = 'machine.diagnostics'
export const MACHINE_FIX = 'machine.fix'
export const MACHINE_REPORT = 'machine.report'

export type MachineKind = 'laptop' | 'desktop' | 'server'
export type MachineLevel = 'green' | 'amber' | 'red' | 'offline'
export type MachineFixID = 'showTopApps' | 'openDocker'
export type DiagnosticState = 'waiting' | 'running' | 'ok' | 'warn' | 'fail'
export type ToolState = 'ok' | 'missing' | 'notRunning'

export interface MachineApp { name: string; bytes: number }

export interface MachineHistoryPoint { at: ISODate; cpu: number; memory: number; disk: number; netBytesPerSec: number }

export interface MachineProject {
  id: number
  name: string
  path: string
  branch: string
  chats: { stage: string }[]
  workers: { role: string }[]
  diskBytes: number
}

export interface MachineAgent {
  id: number
  name: string
  role: string
  project: string
  activity: string
  cpuPercent: number
  memoryBytes: number
  startedAt: ISODate
}

export interface MachineTool { name: string; version?: string; state: ToolState }

export interface DiagnosticCheck {
  id: string
  name: string
  state: DiagnosticState
  result?: string
  note?: string
  fix?: { id: MachineFixID; title: string }
}

export interface DiagnosticsReport {
  state: 'running' | 'done'
  startedAt: ISODate
  durationMs?: number
  checks: DiagnosticCheck[]
}

export interface MachineDetail {
  name: string
  kind: MachineKind
  status: { level: MachineLevel; text: string }
  connection: { kind: 'local' | 'ssh'; text: string }
  model: string
  os: string
  uptimeSeconds: number
  saturnVersion: string
  latencyMs?: number
  health: HostHealth
  network: { interface: string; inBytesPerSec: number; outBytesPerSec: number }
  memoryTopApp?: MachineApp
  history: MachineHistoryPoint[]
  projects: MachineProject[]
  agents: MachineAgent[]
  tools: MachineTool[]
  diagnostics?: DiagnosticsReport
}

export interface MachineFixArgs { fixID: MachineFixID }
export interface MachineFixResult { topApps?: MachineApp[] }
export interface MachineReport { text: string }

export function diagnosticsFromEvent(event: DaemonEvent): DiagnosticsReport | null {
  if (!('machineDiagnostics' in event)) return null
  const value = event.machineDiagnostics
  return '_0' in value ? value._0 : value
}

export interface FleetDestinationArgs { destination: string }

export interface FleetHostStatus {
  destination: string
  name?: string
  daemon?: UUID
  state: 'connecting' | 'connected' | 'disconnected'
  error?: string
}

export interface TaskOriginRef { daemon: UUID; chatId: number; name?: string }

export interface SpecWorkerArgs {
  role: string
  name: string
  reason?: string
  skills?: string[]
  model?: string
  model_reason?: string
}

export interface CreateTaskFromSpecArgs {
  projectId: number
  spec: string
  workflow?: string
  workers?: SpecWorkerArgs[]
  origin: TaskOriginRef
}

export interface CreatedTask { taskId: number; title?: string }

export interface TaskSummariesArgs { taskIds: number[] }

export interface RemoteTaskSummary {
  taskId: number
  projectId: number
  title: string
  status: string
  stage: string
  step?: string
  report?: 'ready-to-merge' | 'needs-you' | 'finished' | 'failed'
  cost: number
}

export interface MessageTaskArgs { taskId: number; message: string }

export const RECHECK_HOST_CAPABILITIES = 'project.recheckHostCapabilities'

export interface SpecDraftInfo {
  version: number
  criteria: number
  url?: string
  reason?: string
  draftId?: string
  brief?: string
  criteriaText?: string[]
  projectId?: number
  projectName?: string
  host?: string
  workers?: SpecWorkerArgs[]
}

export interface RecheckHostCapabilitiesArgs { projectID: number }

export type HostCapability = 'display' | 'headless_browser' | 'xcodebuild' | 'docker' | 'network_egress' | 'sudo'

export interface HostCapabilities {
  host?: string
  available: HostCapability[]
  details: Partial<Record<HostCapability, string>>
  checkedAt: ISODate
}

export interface HostCapabilitiesResult {
  capabilities: HostCapabilities
}

export interface ProjectStatus {
  branch?: string
  worktrees: Array<{ path: string; head?: string; branch?: string; isLocked: boolean; isPrunable: boolean }>
  pruned: Array<{ path: string; head?: string; branch?: string; isLocked: boolean; isPrunable: boolean }>
  orphanedDirectories: string[]
  missing: boolean
  hostCapabilities?: HostCapabilities
}

export type TestingExpectation = 'unit' | 'integration' | 'e2e' | 'screenshots' | 'use_app'

export interface EffectiveExpectationEntry {
  expectation: TestingExpectation
  status: 'kept' | 'fallback' | 'dropped'
  detail?: string
  instruction?: string
}

export interface EffectiveExpectations {
  testing: { expectations: TestingExpectation[]; notes?: string }
  entries: EffectiveExpectationEntry[]
  capabilitiesCheckedAt?: ISODate
  note?: string
}

export const GENERAL_CHAT = 'chat.generalChat'
export const MAIN_CHAT = 'chat.mainChat'
export const NEW_GENERAL_CHAT = 'chat.newGeneralChat'

export type ProjectKind = 'project' | 'global'

export interface PlanTask {
  id: string
  title: string
  details?: string
  agent?: string
  skills?: string[]
  files?: string[]
  model?: string
  model_reason?: string
}

export interface PlanChecker {
  step: string
  model?: string
  model_reason?: string
}

export interface Plan {
  summary: string
  tasks: PlanTask[]
  spec?: Record<string, unknown>
  checkers?: PlanChecker[]
}

export interface ApproveSpecArgs {
  chatID: number
  draftID?: string
}

export interface ChatReply {
  id: number
  projectId: number
  isOnboarding?: boolean
  kind?: 'chat' | 'task'
  parentChatId?: number | null
  lastClearedAt?: ISODate | null
}

export type CommandErrorCode = 'alreadyAnswered' | 'notFound' | 'unknownCommand' | 'invalidArguments' | 'failed' | 'forbidden'

export interface CommandFailure {
  code: CommandErrorCode
  message: string
}

export interface ResultEnvelope {
  id: UUID
  ok?: Base64
  error?: CommandFailure
}

export interface SnapshotHeader {
  seq: number
  size: number
}

export interface SnapshotChunk {
  data: Base64
}

export interface ResyncNotice {
  oldestSeq: number
}

export interface ChangeBatch {
  changes: RowChange[]
  seq: number
}

export interface LiveRetry {
  attempt: number
  maxRetries: number
  delayMS: number
  status?: number
  error?: string
}

export interface LiveAgent {
  isRunning: boolean
  isStopping: boolean
  isQueued: boolean
  canResume: boolean
  isSettingUp: boolean
  setupFailed: boolean
  isUpdatingMemory: boolean
  queuedMessages: string[]
  queuedMessageIds?: number[]
  lastOutputAt?: ISODate
  retryingAt?: ISODate
  apiRetry?: LiveRetry
}

export interface ModelOption {
  id: string
  title: string
  detail: string
  providerID: string
}

export interface DaemonEnvironment {
  hostName: string
  homeDirectory: string
  providerReady: boolean
  autoFailover?: boolean
  agyPath?: string
  agyProblem?: string
  agyModels?: ModelOption[]
  [key: string]: unknown
}

export interface LiveStateWire {
  agents: Record<string, LiveAgent> | Array<number | LiveAgent>
  drivingRunIDs: number[]
  waitingForCapacity: number[]
  apiCooldownUntil?: ISODate
  providerLimits?: Record<string, ISODate>
  usageRevision: number
  environment: DaemonEnvironment
  mcpReady: boolean
  startedAt: ISODate
  mergeQueue?: MergeQueueEntry[]
  spend?: SpendSummary
  planLimits?: PlanLimits
  planAlerts?: PlanLimitAlert[]
  finishProgress?: FinishProgress[]
  hostHealth?: HostHealth
}

export type HostHealthLevel = 'green' | 'amber' | 'red'

export interface HostHealth {
  cpuPercent: number
  load1: number
  load5: number
  cores: number
  memoryPercent: number
  memoryPressure: 'normal' | 'warn' | 'critical'
  diskPercent: number
  diskFreeBytes: number
  level: HostHealthLevel
  problems: string[]
  sampledAt: ISODate
}

export type FinishPhase = 'preparingDelivery' | 'queueing' | 'queued' | 'failed'

export interface FinishProgress {
  runId: number
  phase: FinishPhase
  position?: number
  error?: string
}

export interface SpendSummary {
  weekUSD: number
  monthUSD: number
}

export interface PlanWindow {
  utilization: number
  resetsAt?: ISODate
}

export interface ClaudeLimits {
  session?: PlanWindow
  week?: PlanWindow
  needsSignIn: boolean
  needsKeychainAccess?: boolean
}

export type AntigravityWindow = 'fiveHour' | 'weekly'

export interface AntigravityQuota {
  group: string
  window: AntigravityWindow
  remaining: number
  resetsAt?: ISODate
}

export interface AntigravityLimits {
  quotas: AntigravityQuota[]
  needsSignIn: boolean
  notInstalled: boolean
}

export interface PlanLimits {
  claude?: ClaudeLimits
  antigravity?: AntigravityLimits
  updatedAt: ISODate
}

export interface PlanLimitAlert {
  id: string
  provider: 'claude' | 'antigravity'
  window: 'session' | 'week'
  threshold: number
  utilization: number
  resetsAt?: ISODate
  at: ISODate
}

export type MergeQueueState = 'queued' | 'merging' | 'conflict' | 'resolving' | 'held' | 'merged' | 'failed' | 'removed'

export const MERGE_QUEUE_GROUP_STATES: readonly MergeQueueState[] = ['queued', 'merging', 'conflict', 'resolving', 'held', 'failed']

export const MERGE_QUEUE_STATE_TITLES: Record<MergeQueueState, string> = {
  queued: 'Queued', merging: 'Merging', conflict: 'Conflict', resolving: 'Resolving', held: 'Held', merged: 'Merged', failed: 'Failed', removed: 'Removed',
}

export const MERGE_QUEUE_STATE_TONE: Record<MergeQueueState, string> = {
  queued: 'ready', merging: 'ready', merged: 'ready', resolving: 'need', conflict: 'stuck', failed: 'stuck', held: 'text2', removed: 'text2',
}

export const REMOVE_FROM_MERGE_QUEUE = 'mergeQueue.remove'

export interface RemoveFromMergeQueueArgs {
  taskId: number
}

export function canRemoveFromMergeQueue(state: MergeQueueState): boolean {
  return state !== 'merging' && state !== 'merged' && state !== 'removed'
}

export type MergeReportState = 'resolved' | 'blocked' | 'needs-user'

export const MERGE_REPORT_MARKER = 'merge-report'

export interface MergeQueueEntry {
  id: number
  projectId: number
  taskId: number
  runId: number
  ownerChatId?: number
  title: string
  state: MergeQueueState
  position: number
  conflictFiles: string[]
  holdUntilTaskId?: number
  holdUntilTitle?: string
  error?: string
}

export interface LiveState {
  agents: Map<number, LiveAgent>
  drivingRunIDs: Set<number>
  waitingForCapacity: Set<number>
  usageRevision: number
  hostName: string
  agyModels: ModelOption[]
  autoFailover: boolean
  providerLimits: Record<string, ISODate>
  mergeQueue: MergeQueueEntry[]
  hostHealth: HostHealth | null
  finishProgress: FinishProgress[]
  spend: SpendSummary | null
  planLimits: PlanLimits | null
  planAlerts: PlanLimitAlert[]
}

export type DaemonEvent =
  | { chatTurnEnded: { taskId: number } }
  | { worktreeRemoving: { path: string } }
  | { agentReplied: { agentId: number } }
  | { specDrafted: { projectId: number; taskId: number; path: string } }
  | { specReviewEnded: { taskId: number } }
  | { specFeedbackSent: { taskId: number } }
  | { readChat: Record<string, unknown> }
  | { taskActivity: { taskId: number; lines: TaskActivityLineWire[] } }
  | { machineDiagnostics: DiagnosticsReport | { _0: DiagnosticsReport } }
  | { shuttingDown: Record<string, never> }

type Payload<T> = { _0: T }

export type ProtocolMessage =
  | { event: Payload<DaemonEvent> }
  | { hello: Payload<Hello> }
  | { welcome: Payload<Welcome> }
  | { refused: Payload<Refusal> }
  | { resync: Payload<ResyncNotice> }
  | { snapshotBegin: Payload<SnapshotHeader> }
  | { snapshotChunk: Payload<SnapshotChunk> }
  | { snapshotEnd: Payload<SnapshotHeader> }
  | { changes: Payload<ChangeBatch> }
  | { live: Payload<LiveStateWire> }
  | { command: Payload<CommandEnvelope> }
  | { result: Payload<ResultEnvelope> }
  | { file: Payload<FileRequest> }
  | { fileCancel: Payload<FileRequest> }
  | { fileChunk: Payload<FileChunk> }
  | { bye: Record<string, never> }

export type MessageKind = 'event' | 'hello' | 'welcome' | 'refused' | 'resync' | 'snapshotBegin' | 'snapshotChunk'
  | 'snapshotEnd' | 'changes' | 'live' | 'command' | 'result' | 'file' | 'fileCancel' | 'fileChunk' | 'bye'

export interface MessagePayloads {
  event: DaemonEvent
  hello: Hello
  welcome: Welcome
  refused: Refusal
  resync: ResyncNotice
  snapshotBegin: SnapshotHeader
  snapshotChunk: SnapshotChunk
  snapshotEnd: SnapshotHeader
  changes: ChangeBatch
  live: LiveStateWire
  command: CommandEnvelope
  result: ResultEnvelope
  file: FileRequest
  fileCancel: FileRequest
  fileChunk: FileChunk
  bye: undefined
}

export type Decoded = { [K in MessageKind]: { kind: K; value: MessagePayloads[K] } }[MessageKind]

export function encodeMessage<K extends MessageKind>(kind: K, value: MessagePayloads[K]): string {
  if (kind === 'bye') return JSON.stringify({ bye: {} })
  return JSON.stringify({ [kind]: { _0: value } })
}

export function decodeMessage(text: string): Decoded {
  const object = JSON.parse(text) as Record<string, { _0?: unknown }>
  const kind = Object.keys(object)[0] as MessageKind
  if (!kind) throw new Error('Empty protocol message')
  const value = kind === 'bye' ? undefined : object[kind]?._0
  return { kind, value } as Decoded
}

export function decodeLive(wire: LiveStateWire): LiveState {
  const agents = new Map<number, LiveAgent>()
  if (Array.isArray(wire.agents)) {
    for (let index = 0; index + 1 < wire.agents.length; index += 2) {
      agents.set(Number(wire.agents[index]), wire.agents[index + 1] as LiveAgent)
    }
  } else {
    for (const [key, agent] of Object.entries(wire.agents ?? {})) agents.set(Number(key), agent)
  }
  return {
    agents,
    drivingRunIDs: new Set(wire.drivingRunIDs ?? []),
    waitingForCapacity: new Set(wire.waitingForCapacity ?? []),
    usageRevision: wire.usageRevision ?? 0,
    hostName: wire.environment?.hostName ?? '',
    agyModels: wire.environment?.agyModels ?? [],
    autoFailover: wire.environment?.autoFailover ?? true,
    providerLimits: wire.providerLimits ?? {},
    mergeQueue: wire.mergeQueue ?? [],
    hostHealth: wire.hostHealth ?? null,
    finishProgress: wire.finishProgress ?? [],
    spend: wire.spend ?? null,
    planLimits: wire.planLimits ?? null,
    planAlerts: wire.planAlerts ?? [],
  }
}

export function emptyLive(): LiveState {
  return {
    agents: new Map(),
    drivingRunIDs: new Set(),
    waitingForCapacity: new Set(),
    usageRevision: 0,
    hostName: '',
    agyModels: [],
    autoFailover: true,
    providerLimits: {},
    mergeQueue: [],
    hostHealth: null,
    finishProgress: [],
    spend: null,
    planLimits: null,
    planAlerts: [],
  }
}

export function toBase64(bytes: Uint8Array): string {
  let binary = ''
  const step = 0x8000
  for (let index = 0; index < bytes.length; index += step) {
    binary += String.fromCharCode(...bytes.subarray(index, index + step))
  }
  return btoa(binary)
}

export function fromBase64(text: string): Uint8Array {
  const binary = atob(text)
  const bytes = new Uint8Array(binary.length)
  for (let index = 0; index < binary.length; index++) bytes[index] = binary.charCodeAt(index)
  return bytes
}

export function encodeJSONData(value: unknown): Base64 {
  return toBase64(new TextEncoder().encode(JSON.stringify(value)))
}

export function decodeJSONData<T>(data: Base64): T {
  return JSON.parse(new TextDecoder().decode(fromBase64(data))) as T
}

export function newUUID(): UUID {
  if (typeof crypto.randomUUID === 'function') return crypto.randomUUID().toUpperCase()
  const bytes = new Uint8Array(16)
  crypto.getRandomValues(bytes)
  bytes[6] = (bytes[6] & 0x0f) | 0x40
  bytes[8] = (bytes[8] & 0x3f) | 0x80
  const hex = Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('')
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`.toUpperCase()
}
