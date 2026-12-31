export const PROTOCOL_VERSION = 1

export type UUID = string
export type Base64 = string
export type ISODate = string

export type DBValue = null | { i: number } | { r: number } | { t: string } | { b: Base64 }

type ChangeOperation = 'upsert' | 'delete'

export interface RowChange {
  seq: number
  table: string
  op: ChangeOperation
  rowID: number
  row?: Record<string, DBValue>
}

interface DaemonIdentity {
  id: UUID
  name: string
  protocolVersion: number
}

export interface Hello {
  clientID: UUID
  protocolVersion: number
  daemonID?: UUID
  lastSeq?: number
  peer?: DaemonIdentity
}

export interface Welcome {
  daemon: DaemonIdentity
  protocolVersion: number
  buildVersion: string
  daemonVersion?: string
}

type RefusalCode = 'daemonTooOld' | 'clientTooOld' | 'badRequest'

interface Refusal {
  code: RefusalCode
  message: string
  daemonProtocolVersion: number
}

export type FileKind = 'transcript' | 'evidence' | 'specDraft' | 'attachment' | 'agentFile'

interface FileRequest {
  requestID: UUID
  kind: FileKind
  id: string
  offset: number
  follow: boolean
}

interface FileChunk {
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

export const SET_PLAN_OPTIONS = 'chat.setPlanOptions'
export const SET_MODEL = 'chat.setModel'

export type PlanMode = 'spec' | 'vibe' | 'auto'
export type GrillLevel = 'low' | 'default' | 'high'
export interface SetPlanOptionsArgs { chatID: number; planMode: PlanMode | null; grillLevel: GrillLevel | null }
// The daemon writes both columns, so always send both current values; null clears one.
export interface SetModelArgs { chatID: number; model: string | null; effort: string | null }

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

type ActivityKind = 'edited' | 'ranTests' | 'ranE2ETests' | 'builtApp' | 'tookScreenshots' | 'checkedScreenshots'
  | 'ranCommands' | 'read' | 'searched' | 'fetchedWeb' | 'other'

export interface ActivityAction {
  kind: ActivityKind
  key: string
  label: string
  count: number
  files?: string[]
  name?: string
}

interface ActivityToolCall {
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

export const PROJECT_ORIGIN_STATUS = 'project.originStatus'
export const PROJECT_PUSH = 'project.push'
export const RUN_CRITERIA = 'run.criteria'

export interface ProjectArgs { projectId: number }
export interface RunCriteriaArgs { runId: number }

export interface OriginCommit { sha: string; subject: string; date: ISODate }

export interface OriginStatus {
  branch: string
  upstream?: string
  ahead: number
  behind: number
  recent: OriginCommit[]
  checkedAt: ISODate
  error?: string
}

export interface ProjectPushResult { ok: boolean; output: string }

export type CriterionStatus = 'pass' | 'fail' | 'notVerified' | 'pending'

export interface CriterionResult { criterion: string; status: CriterionStatus; evidence?: string }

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

const FLEET_REGISTER = 'fleet.register'
const FLEET_UNREGISTER = 'fleet.unregister'
export const FLEET_LIST = 'fleet.list'

export const UNAUTHORIZED_CLOSE = 4401
export const UNKNOWN_MACHINE_CLOSE = 4404
export const UNREACHABLE_CLOSE = 4502
const CREATE_TASK_FROM_SPEC = 'chat.createTaskFromSpec'
const MESSAGE_TASK = 'chat.messageTask'

export const REMOTE_DEVICE_DENIED_COMMANDS = [CREATE_TASK_FROM_SPEC, MESSAGE_TASK, FLEET_REGISTER, FLEET_UNREGISTER]

export const MACHINE_DETAIL = 'machine.detail'
export const MACHINE_RUN_DIAGNOSTICS = 'machine.runDiagnostics'
export const MACHINE_FIX = 'machine.fix'
export const MACHINE_REPORT = 'machine.report'

type MachineKind = 'laptop' | 'desktop' | 'server'
type MachineLevel = 'green' | 'amber' | 'red' | 'offline'
export type MachineFixID = 'showTopApps' | 'openDocker'
type DiagnosticState = 'waiting' | 'running' | 'ok' | 'warn' | 'fail'
type ToolState = 'ok' | 'missing' | 'notRunning'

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
  daemonVersion?: string
  daemonUpdateAvailable?: boolean | null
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

export const AGENT_CLIS_LIST = 'agentCLIs.list'
export const AGENT_CLIS_CHECK = 'agentCLIs.check'
export const AGENT_CLIS_UPDATE = 'agentCLIs.update'

export type AgentCLIProvider = 'claude' | 'antigravity'
export type AgentCLIState = 'idle' | 'checking' | 'updating' | 'failed'

export interface AgentCLI {
  provider: AgentCLIProvider
  name: string
  installedVersion?: string
  latestVersion?: string
  updateAvailable: boolean
  state: AgentCLIState
  error?: string
  checkedAt?: ISODate
}

export interface AgentCLIList { agents: AgentCLI[] }
export interface AgentCLIUpdateArgs { provider: AgentCLIProvider }
export interface AgentCLIUpdateResult { agent: AgentCLI }

export function agentCLIsFromEvent(event: DaemonEvent): AgentCLI[] | null {
  return 'agentCLIs' in event ? event.agentCLIs.agents : null
}

export function diagnosticsFromEvent(event: DaemonEvent): DiagnosticsReport | null {
  if (!('machineDiagnostics' in event)) return null
  const value = event.machineDiagnostics
  return '_0' in value ? value._0 : value
}

export interface FleetHostStatus {
  destination: string
  name?: string
  daemon?: UUID
  state: 'connecting' | 'connected' | 'disconnected'
  error?: string
}

export interface SpecWorkerArgs {
  role: string
  name: string
  reason?: string
  skills?: string[]
  model?: string
  model_reason?: string
  leadRole?: string
  leadModel?: string
}

export interface SpecTaskInfo {
  key: string
  title: string
  brief: string
  dependsOn: string[]
  workers: SpecWorkerArgs[]
  taskId?: number
  status?: ChatStatus
  stage?: string
}

export type ChatStatus = 'incoming' | 'running' | 'waitingOnYou' | 'done' | 'failed' | 'dismissed'

export interface ChatDependent {
  id: number
  title: string
}

export const CHAT_DEPENDENTS = 'chat.dependents'
export const HAS_DEPENDENTS = 'hasDependents'

export interface ChatDependentsArgs {
  chatID: number
}

export interface ChatDependentsReply {
  dependents: ChatDependent[]
}

export interface DeleteChatArgs {
  chatID: number
  withDependents?: boolean
}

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
  tasks?: SpecTaskInfo[]
  majorTaskId?: number
}

export const GENERAL_CHAT = 'chat.generalChat'
export const MAIN_CHAT = 'chat.mainChat'
export const NEW_GENERAL_CHAT = 'chat.newGeneralChat'

export type ProjectKind = 'project' | 'global'

export interface TaskMachine { daemonID: string; name: string }

export interface ProjectMachine {
  daemonID: string
  name: string
  path: string
  memberProjectID: number
  isHome: boolean
  isReachable: boolean
  removedAt?: string
}

export interface ProjectMachinesResult { home: ProjectMachine; machines: ProjectMachine[] }

export interface TaskSummaryWire { machine: TaskMachine }

export const UPDATE_SPEC_WORKER = 'chat.updateSpecWorker'
export const STOP_TASK = 'chat.stopTask'

export interface UpdateSpecWorkerArgs {
  chatID: number
  draftID?: string
  taskKey?: string
  index: number
  role?: string
  model?: string
}

export interface StopTaskArgs {
  chatID: number
}

export interface StopTaskReply {
  stoppedAt: ISODate
}

export interface GateFindingFile {
  path: string
  note?: string
}

export interface GateFindingWire {
  kind: string
  severity: 'blocking' | 'warning'
  title: string
  detail: string
  file?: string
  line?: number
  agentName?: string
  value?: number
  limit?: number
  files?: GateFindingFile[]
}

export interface ApproveSpecArgs {
  chatID: number
  draftID?: string
}

export interface DenySpecArgs {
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

type CommandErrorCode =
  | 'alreadyAnswered'
  | 'notFound'
  | 'unknownCommand'
  | 'invalidArguments'
  | 'failed'
  | 'forbidden'
  | 'hasDependents'
  | 'differentHistory'
  | 'notARepository'
  | 'alreadyLinked'
  | 'unreachable'
  | 'isHome'

export interface CommandFailure {
  code: CommandErrorCode
  message: string
}

export interface ResultEnvelope {
  id: UUID
  ok?: Base64
  error?: CommandFailure
}

interface SnapshotHeader {
  seq: number
  size: number
}

interface SnapshotChunk {
  data: Base64
}

interface ResyncNotice {
  oldestSeq: number
}

export interface ChangeBatch {
  changes: RowChange[]
  seq: number
}

interface LiveRetry {
  attempt: number
  maxRetries: number
  delayMS: number
  status?: number
  error?: string
}

export interface LiveBackgroundJob {
  id: string
  kind: 'shell' | 'monitor' | 'agent' | 'other'
  title: string
  command?: string
  startedAt: string
}

interface LiveAgent {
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
  backgroundJobs?: LiveBackgroundJob[]
}

export interface ModelOption {
  id: string
  title: string
  detail: string
  providerID: string
}

interface DaemonEnvironment {
  hostName: string
  homeDirectory: string
  providerReady: boolean
  autoFailover?: boolean
  agyPath?: string
  agyProblem?: string
  agyModels?: ModelOption[]
  agyAccount?: string
  agyReady?: boolean
  [key: string]: unknown
}

export interface LiveStateWire {
  agents: Record<string, LiveAgent> | Array<number | LiveAgent>
  drivingRunIDs: number[]
  waitingForCapacity: number[]
  apiCooldownUntil?: ISODate
  providerLimits?: Record<string, ISODate>
  claudeModelVersions?: Record<string, string>
  usageRevision: number
  environment: DaemonEnvironment
  mcpReady: boolean
  startedAt: ISODate
  mergeQueue?: MergeQueueEntry[]
  spend?: SpendSummary
  planLimits?: PlanLimits
  planAlerts?: PlanLimitAlert[]
  planLimitGuards?: PlanLimitGuard[]
  finishProgress?: FinishProgress[]
  hostHealth?: HostHealth
  explorers?: Record<string, LiveExplorerRun>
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

type FinishPhase = 'preparingDelivery' | 'queueing' | 'queued' | 'failed'

export interface FinishProgress {
  runId: number
  phase: FinishPhase
  position?: number
  error?: string
}

interface SpendSummary {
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

type AntigravityWindow = 'fiveHour' | 'weekly'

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

export type AgentProvider = 'claude' | 'antigravity'

export interface PlanLimitGuard {
  provider: AgentProvider
  window: string
  utilization: number
  resetsAt?: ISODate
}

export const SET_PLAN_LIMIT_THRESHOLD = 'settings.setPlanLimitThreshold'
export const RESOLVE_HOLD = 'run.resolveHold'

export const RESET_ALL_DATA = 'reset_all_data'
export const RESET_ALL_DATA_CONFIRMATION = 'RESET'

export interface SetPlanLimitThresholdArgs { threshold: number }
export interface ResetAllDataArgs { confirm: typeof RESET_ALL_DATA_CONFIRMATION }
export interface ResetAllDataReply { ok: true }
export interface ResolveHoldArgs { runID: number; action: 'continue' | 'fail' | 'retry' }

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

export const MERGE_QUEUE_REORDER = 'mergeQueue.reorder'

export interface ReorderMergeQueueArgs {
  projectId: number
  taskIds: number[]
}

export function canReorderInMergeQueue(state: MergeQueueState): boolean {
  return state === 'queued' || state === 'held'
}

export function moveInMergeQueue(entries: MergeQueueEntry[], taskId: number, offset: -1 | 1): number[] | undefined {
  const siblings = entries.filter((entry) => entry.projectId === entries.find((item) => item.taskId === taskId)?.projectId)
  const from = siblings.findIndex((entry) => entry.taskId === taskId)
  const to = from + offset
  if (from < 0 || to < 0 || to >= siblings.length) return undefined
  if (!canReorderInMergeQueue(siblings[from].state) || !canReorderInMergeQueue(siblings[to].state)) return undefined
  const ids = siblings.map((entry) => entry.taskId)
  ;[ids[from], ids[to]] = [ids[to], ids[from]]
  return ids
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
  claudeModelVersions: Record<string, string>
  mergeQueue: MergeQueueEntry[]
  hostHealth: HostHealth | null
  finishProgress: FinishProgress[]
  spend: SpendSummary | null
  planLimits: PlanLimits | null
  planAlerts: PlanLimitAlert[]
  planLimitGuards: PlanLimitGuard[]
}

export function planLimitGuardsFromEvent(event: DaemonEvent): PlanLimitGuard[] | null {
  return 'planLimit.changed' in event ? event['planLimit.changed'].guards : null
}

export type AppInstanceState = 'starting' | 'running' | 'stopped' | 'failed'

export interface AppInstance {
  projectId: number
  name: string
  command: string
  directory: string
  branch?: string | null
  state: AppInstanceState
  ports: number[]
  startedAt?: ISODate | null
  exitCode?: number | null
  error?: string | null
  framework?: string | null
  memoryBytes?: number | null
  lastLog?: AppLogLine | null
}

export interface AppLogLine {
  date: ISODate
  text: string
  isError: boolean
}

export const APP_LIST = 'app.list'
export const APP_START = 'app.start'
export const APP_STOP = 'app.stop'
export const APP_RESTART = 'app.restart'
export const APP_LOGS = 'app.logs'

export interface AppListArgs {
  projectID: number
}

export interface AppStartArgs {
  projectID: number
  name: string
  command?: string
  directory?: string
  port?: number
}

export interface AppStopArgs {
  projectID: number
  name: string
}

export interface AppRestartArgs {
  projectID: number
  name: string
}

export interface AppLogsArgs {
  projectID: number
  name: string
  limit?: number
}

export interface AppCommandResponses {
  'app.list': AppInstance[]
  'app.start': AppInstance
  'app.stop': AppInstance
  'app.restart': AppInstance
  'app.logs': AppLogLine[]
}

export interface AppInstancesEvent {
  projectId: number
  instances: AppInstance[]
}

export function appInstancesFromEvent(event: DaemonEvent): AppInstancesEvent | null {
  return 'app.instances' in event ? event['app.instances'] : null
}

export interface EnvVariable {
  name: string
  hasValue: boolean
  requested: boolean
  requestedBy?: string | null
  reason?: string | null
  requestedAt?: ISODate | null
  touchedAt?: ISODate | null
}

export const ENV_LIST = 'env.list'
export const ENV_REQUEST = 'env.request'
export const ENV_TOUCH = 'env.touch'

export interface EnvListArgs {
  projectId: number
}

export interface EnvRequestArgs {
  projectId: number
  name: string
  reason: string
}

export interface EnvTouchArgs {
  projectId: number
  name: string
}

export interface EnvCommandResponses {
  'env.list': { variables: EnvVariable[] }
  'env.request': { variable: EnvVariable }
  'env.touch': { variable: EnvVariable }
}

export interface EnvChangedEvent {
  projectId: number
  variables: EnvVariable[]
}

export function envChangedFromEvent(event: DaemonEvent): EnvChangedEvent | null {
  return 'env.changed' in event ? event['env.changed'] : null
}

export type DaemonEvent =
  | { 'planLimit.changed': { guards: PlanLimitGuard[] } }
  | { 'env.changed': EnvChangedEvent }
  | { chatTurnEnded: { taskId: number } }
  | { worktreeRemoving: { path: string } }
  | { agentReplied: { agentId: number } }
  | { specDrafted: { projectId: number; taskId: number; path: string } }
  | { specReviewEnded: { taskId: number } }
  | { specFeedbackSent: { taskId: number } }
  | { readChat: Record<string, unknown> }
  | { taskActivity: { taskId: number; lines: TaskActivityLineWire[] } }
  | { machineDiagnostics: DiagnosticsReport | { _0: DiagnosticsReport } }
  | { evalProgress: { _0: { runID: string; caseID: string; attempt: number; status: 'queued' | 'running' | 'passed' | 'failed' | 'cancelled'; costUSD: number } } }
  | { agentCLIs: { agents: AgentCLI[] } }
  | { 'app.instances': AppInstancesEvent }
  | { shuttingDown: Record<string, never> }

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
    claudeModelVersions: wire.claudeModelVersions ?? {},
    mergeQueue: wire.mergeQueue ?? [],
    hostHealth: wire.hostHealth ?? null,
    finishProgress: wire.finishProgress ?? [],
    spend: wire.spend ?? null,
    planLimits: wire.planLimits ?? null,
    planAlerts: wire.planAlerts ?? [],
    planLimitGuards: wire.planLimitGuards ?? [],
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
    claudeModelVersions: {},
    mergeQueue: [],
    hostHealth: null,
    finishProgress: [],
    spend: null,
    planLimits: null,
    planAlerts: [],
    planLimitGuards: [],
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

export const EXPLORER_GET = 'explorer.get'
export const EXPLORER_GENERATE = 'explorer.generate'
export const EXPLORER_CANCEL = 'explorer.cancel'

export interface ExplorerGetArgs {
  projectID: number
}

export interface ExplorerGenerateArgs {
  projectID: number
}

export interface ExplorerCancelArgs {
  projectID: number
}

export interface ExplorerGenerateResult {
  started: boolean
}

export type ExplorerLevel = 'root' | 'group' | 'item' | 'external'

export type ExplorerTone = 'accent' | 'build' | 'done' | 'review' | 'need' | 'neutral'

export interface ExplorerLink {
  to: string
  label?: string
}

export interface ExplorerStat {
  k: string
  v: string
}

export type ExplorerSectionKind = 'table' | 'list' | 'text' | 'code'

export interface ExplorerSection {
  id: string
  title: string
  kind: ExplorerSectionKind
  columns?: string[]
  rows?: string[][]
  items?: string[]
  text?: string
}

export interface ExplorerUse {
  itemId: string
  how: string
}

export interface ExplorerStoredIn {
  name: string
  detail: string
}

export interface ExplorerPage {
  about: string
  stats: ExplorerStat[]
  sections: ExplorerSection[]
  usedBy: ExplorerUse[]
  storedIn?: ExplorerStoredIn
}

export interface ExplorerItemWork {
  taskId: number
  title: string
  status: ChatStatus
  stage: string
  change: 'new' | 'changed'
  at: ISODate
}

export interface ExplorerItemInfo {
  projectId: number
  id: string
  parentId?: string
  part: string
  level: ExplorerLevel
  kind: string
  kindLabel: string
  tone: ExplorerTone
  name: string
  sub?: string
  path?: string
  line?: number
  files: string[]
  fileHashes: Record<string, string>
  notes: string
  page: ExplorerPage
  links: ExplorerLink[]
  updatedAt: ISODate
  work: ExplorerItemWork[]
}

export interface ExplorerSnapshotInfo {
  commit?: string
  generatedAt?: ISODate
  model?: string
  baseHead: string
  outOfDate: boolean
  items: ExplorerItemInfo[]
}

export interface LiveExplorerRun {
  phase: 'mapping' | 'writing' | 'saving'
  done: number
  total: number
  startedAt: ISODate
  error?: string
  recent?: ExplorerActivity[]
}

export interface ExplorerActivity {
  at: ISODate
  tool: string
  detail: string
}
