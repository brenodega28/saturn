import type { AgentProvider, LiveState, MergeQueueEntry, MergeReportState, TaskMachine } from './protocol'
import { providersOf } from './providers'
import { MERGE_QUEUE_GROUP_STATES, MERGE_REPORT_MARKER } from './protocol'
import type { Agent, AgentKind, Chat, PipelineStep, Project, Records, Run, RunHold } from './records'
import { agentKind, isActiveRun, KIND_NAMES, ownsChat, runHold, runPipeline } from './records'

export type ChatStage = 'readyToMerge' | 'queuedToMerge' | 'needsYou' | 'stuck' | 'building' | 'inReview' | 'waiting' | 'finished' | 'done' | 'dropped' | 'idle'
export type ChatGroup = 'mergeQueue' | 'readyToMerge' | 'needsYou' | 'inProgress' | 'notStarted' | 'finished'

export const STAGE_TITLES: Record<ChatStage, string> = {
  readyToMerge: 'Ready to merge', queuedToMerge: 'Queued to merge', needsYou: 'Needs you', stuck: 'Stuck · needs you', building: 'Building', inReview: 'In review',
  waiting: 'Waiting', finished: 'Finished', done: 'Resolved', dropped: 'Closed', idle: 'Open',
}

export const STAGE_TONE: Record<ChatStage, string> = {
  readyToMerge: 'ready', queuedToMerge: 'ready', needsYou: 'need', stuck: 'stuck', building: 'build', inReview: 'review', waiting: 'idle', finished: 'done', done: 'done', idle: 'idle', dropped: 'text2',
}

export function waitingLabel(waitingOn: string[]): string {
  if (waitingOn.length === 0) return STAGE_TITLES.waiting
  return waitingOn.length === 1 ? `Waiting on ${waitingOn[0]}` : `Waiting on ${waitingOn[0]} +${waitingOn.length - 1}`
}

export function stageLabel(stage: ChatStage, waitingOn: string[] = []): string {
  return stage === 'waiting' ? waitingLabel(waitingOn) : STAGE_TITLES[stage]
}

export function waitingOnTitles(chat: Pick<Chat, 'dependsOnTaskIds'>, chats: Chat[], runs: Pick<Run, 'taskId' | 'mergedAt'>[]): string[] {
  const merged = new Set(runs.filter((run) => run.mergedAt).map((run) => run.taskId))
  const titles = new Map(chats.map((candidate) => [candidate.id, candidate.title]))
  return (chat.dependsOnTaskIds ?? []).filter((id) => titles.has(id) && !merged.has(id)).map((id) => titles.get(id) || 'Untitled task')
}

export interface StageFacts {
  closeReason?: string | null
  isClosed?: boolean
  isFinished?: boolean
  latestRun?: Pick<Run, 'status'> | null
  currentStep?: Pick<PipelineStep, 'kind'> | null
  hold?: Pick<RunHold, 'reason'> | null
  openRequests?: string[]
  pendingPermissions?: number
  hasOpenProposal?: boolean
  commanderIsWorking?: boolean
  waitingOn?: string[]
}

const STUCK_KINDS = new Set(['failure', 'loop_limit'])
const STUCK_HOLDS = new Set(['step_failed', 'timed_out', 'loop_limit'])
const READY_TO_MERGE_KINDS = new Set(['notice', 'pin_review', 'approval'])

export function chatStage(facts: StageFacts): ChatStage {
  if (facts.isClosed) return facts.closeReason === 'dropped' ? 'dropped' : 'done'
  const requests = facts.openRequests ?? []
  if ((facts.waitingOn?.length ?? 0) > 0 && !facts.latestRun) return 'waiting'
  if (facts.hold && STUCK_HOLDS.has(facts.hold.reason)) return 'stuck'
  if (requests.some((kind) => STUCK_KINDS.has(kind))) return 'stuck'
  const run = facts.latestRun
  if (run && (run.status === 'failed' || run.status === 'interrupted')) return 'stuck'
  if (facts.hold?.reason === 'approval' && isOnlyAwaitingApproval(facts, requests)) return 'readyToMerge'
  if (facts.hold || (facts.pendingPermissions ?? 0) > 0 || facts.hasOpenProposal) return 'needsYou'
  if (requests.some((kind) => kind !== 'notice' && kind !== 'pin_review')) return 'needsYou'
  if (run?.status === 'queuedToMerge') return 'queuedToMerge'
  if (run && isActiveRun(run)) {
    return facts.currentStep?.kind === 'check' || facts.currentStep?.kind === 'gates' ? 'inReview' : 'building'
  }
  if (facts.commanderIsWorking) return 'building'
  if (facts.isFinished) return 'finished'
  if (run && run.status === 'succeeded') return 'finished'
  return 'idle'
}

function isOnlyAwaitingApproval(facts: StageFacts, requests: string[]): boolean {
  return (facts.pendingPermissions ?? 0) === 0 && !facts.hasOpenProposal && requests.every((kind) => READY_TO_MERGE_KINDS.has(kind))
}

export function needsAttention(stage: ChatStage): boolean {
  return stage === 'needsYou' || stage === 'stuck'
}

function groupOf(stage: ChatStage): ChatGroup | null {
  switch (stage) {
    case 'readyToMerge':
      return 'readyToMerge'
    case 'needsYou':
    case 'stuck':
      return 'needsYou'
    case 'queuedToMerge':
    case 'inReview':
    case 'building':
      return 'inProgress'
    case 'idle':
    case 'waiting':
      return 'notStarted'
    case 'finished':
      return 'finished'
    default:
      return null
  }
}

const GROUP_RANK: Record<ChatStage, number> = { readyToMerge: 0, needsYou: 1, stuck: 2, queuedToMerge: 3, inReview: 3, building: 4, idle: 5, waiting: 5, finished: 6, done: 7, dropped: 8 }

function isInMergeQueue(entry: Pick<MergeQueueEntry, 'state'> | null | undefined): boolean {
  return !!entry && MERGE_QUEUE_GROUP_STATES.includes(entry.state)
}

export function queueEntryOf(chat: Pick<Chat, 'id' | 'projectId' | 'kind'>, live: Pick<LiveState, 'mergeQueue'>): MergeQueueEntry | null {
  if (chat.kind !== 'task') return null
  return live.mergeQueue.find((entry) => entry.taskId === chat.id && entry.projectId === chat.projectId && isInMergeQueue(entry)) ?? null
}

interface Groupable {
  stage: ChatStage
  lastActivity: Date
  queueEntry?: MergeQueueEntry | null
}

export function groupChats<T extends Groupable>(items: T[]): Record<ChatGroup, T[]> {
  const groups: Record<ChatGroup, T[]> = { mergeQueue: [], readyToMerge: [], needsYou: [], inProgress: [], notStarted: [], finished: [] }
  const indexed = items.map((item, offset) => ({ item, offset }))
  groups.mergeQueue = indexed
    .filter(({ item }) => isInMergeQueue(item.queueEntry))
    .sort((left, right) => {
      const [a, b] = [left.item.queueEntry!, right.item.queueEntry!]
      return a.position - b.position || a.projectId - b.projectId || left.offset - right.offset
    })
    .map(({ item }) => item)
  const sorted = indexed
    .filter(({ item }) => !isInMergeQueue(item.queueEntry))
    .sort((left, right) => {
      const rank = GROUP_RANK[left.item.stage] - GROUP_RANK[right.item.stage]
      if (rank !== 0) return rank
      const time = right.item.lastActivity.getTime() - left.item.lastActivity.getTime()
      if (time !== 0) return time
      return left.offset - right.offset
    })
  for (const { item } of sorted) {
    const group = groupOf(item.stage)
    if (group) groups[group].push(item)
  }
  return groups
}

export function isHiddenAgent(agent: Pick<Agent, 'role'>): boolean {
  return agent.role === 'merger'
}

export interface ChatSummary {
  chat: Chat
  project: Project
  stage: ChatStage
  waitingOn: string[]
  lastActivity: Date
  workers: Agent[]
  providers: AgentProvider[]
  isUnread: boolean
  costUSD: number
  latestRun: Run | null
  hold: RunHold | null
  queueEntry: MergeQueueEntry | null
  daemonID?: string
  machine?: string
  taskMachine?: TaskMachine
  closedChildCount?: number
  majorTask?: MajorTaskGroup<ChatSummary>
}

export interface MajorTaskGroup<T> {
  children: T[]
  resolved: number
  total: number
}

function later(left: Date | undefined, right: Date): Date {
  return left && left > right ? left : right
}

function latestRun(runs: Run[]): Run | null {
  let best: Run | null = null
  for (const run of runs) {
    if (!best || run.startedAt > best.startedAt || (run.startedAt.getTime() === best.startedAt.getTime() && run.id > best.id)) best = run
  }
  return best
}

function chatSpend(records: Records): Map<number, number> {
  const runs = new Map(records.runs.map((run) => [run.id, run]))
  const agents = new Map(records.agents.map((agent) => [agent.id, agent]))
  const spend = new Map<number, number>()
  for (const entry of records.usage) {
    const run = entry.runId !== null ? runs.get(entry.runId) : undefined
    const agent = entry.agentId !== null ? agents.get(entry.agentId) : undefined
    const agentRun = agent?.runId !== null && agent?.runId !== undefined ? runs.get(agent.runId) : undefined
    const chatID = run?.taskId ?? agent?.taskId ?? agentRun?.taskId
    if (chatID === undefined || chatID === null) continue
    spend.set(chatID, (spend.get(chatID) ?? 0) + entry.costUSD)
  }
  return spend
}

export function chatOwner(records: Records, chatID: number): Agent | undefined {
  let owner: Agent | undefined
  for (const agent of records.agents) {
    if (agent.taskId === chatID && (!owner || agent.id < owner.id)) owner = agent
  }
  return owner
}

export function chatOfAgent(records: Records, agent: Agent): number | null {
  if (agent.taskId !== null) return agent.taskId
  if (agent.runId === null) return null
  return records.runs.find((run) => run.id === agent.runId)?.taskId ?? null
}

export function chatSummaries(records: Records, live: LiveState): { open: ChatSummary[]; closed: ChatSummary[] } {
  const projects = records.projects.filter((project) => project.isOpen)
  const projectIDs = new Set(projects.map((project) => project.id))
  const spend = chatSpend(records)
  const openRequests = new Map<number, string[]>()
  for (const request of records.requests) {
    if (request.status !== 'open' || request.taskId === null || !projectIDs.has(request.projectId)) continue
    openRequests.set(request.taskId, [...(openRequests.get(request.taskId) ?? []), request.kind])
  }
  const runsByChat = new Map<number, Run[]>()
  for (const run of records.runs) runsByChat.set(run.taskId, [...(runsByChat.get(run.taskId) ?? []), run])
  const chatOfRun = new Map(records.runs.map((run) => [run.id, run.taskId]))
  const activity = new Map<number, Date>()
  const touch = (chatID: number, at: Date | null) => {
    if (at) activity.set(chatID, later(activity.get(chatID), at))
  }
  const proposals = new Set<number>()
  const permissions = new Map<number, number>()
  const hasMessages = new Set<number>()
  const closedChats = new Set(records.chats.filter((chat) => chat.closedAt).map((chat) => chat.id))
  for (const message of records.messages) {
    hasMessages.add(message.taskId)
    if (message.kind !== 'user') touch(message.taskId, message.createdAt)
    if (message.kind === 'proposal' && message.status === 'open') proposals.add(message.taskId)
    if (message.kind === 'permission' && message.permissionStatus === 'pending' && !closedChats.has(message.taskId)) {
      permissions.set(message.taskId, (permissions.get(message.taskId) ?? 0) + 1)
    }
  }
  const hasRequests = new Set<number>()
  for (const request of records.requests) {
    if (request.taskId === null) continue
    hasRequests.add(request.taskId)
    touch(request.taskId, request.createdAt)
  }
  for (const run of records.runs) touch(run.taskId, run.endedAt ?? run.startedAt)
  const workersByChat = new Map<number, Agent[]>()
  const owners = new Map<number, Agent>()
  for (const agent of records.agents) {
    if (agent.taskId !== null) {
      const current = owners.get(agent.taskId)
      if (!current || agent.id < current.id) owners.set(agent.taskId, agent)
    }
  }
  for (const agent of [...records.agents].sort((a, b) => a.id - b.id)) {
    if (!projectIDs.has(agent.projectId) || ownsChat(agentKind(agent)) || agent.archivedAt) continue
    const chatID = agent.taskId ?? (agent.runId !== null ? chatOfRun.get(agent.runId) : undefined)
    if (chatID === undefined || chatID === null) continue
    workersByChat.set(chatID, [...(workersByChat.get(chatID) ?? []), agent])
  }
  const modelsByChat = new Map<number, string[]>()
  for (const agent of [...records.agents].sort((a, b) => a.id - b.id)) {
    const chatID = agent.taskId ?? (agent.runId !== null ? chatOfRun.get(agent.runId) : undefined)
    if (chatID === undefined || chatID === null || !agent.model) continue
    modelsByChat.set(chatID, [...(modelsByChat.get(chatID) ?? []), agent.model])
  }
  const open: ChatSummary[] = []
  const closed: ChatSummary[] = []
  for (const chat of records.chats) {
    if (!projectIDs.has(chat.projectId)) continue
    const project = projects.find((candidate) => candidate.id === chat.projectId)!
    const isGeneralChat = isGlobalProject(project) && chat.kind === 'chat' && !chat.closedAt
    if (!isGeneralChat && !runsByChat.has(chat.id) && !hasMessages.has(chat.id) && !hasRequests.has(chat.id)) continue
    const latest = latestRun(runsByChat.get(chat.id) ?? [])
    const hold = latest ? runHold(latest) : null
    const owner = owners.get(chat.id)
    const liveOwner = owner ? live.agents.get(owner.id) : undefined
    const step = latest?.currentStep ? runPipeline(latest).steps.find((candidate) => candidate.id === latest.currentStep) : undefined
    const waitingOn = waitingOnTitles(chat, records.chats, records.runs)
    const stage = chatStage({
      waitingOn,
      closeReason: chat.closeReason, isClosed: chat.closedAt !== null, isFinished: chat.finishedAt !== null && chat.closedAt === null,
      latestRun: latest, currentStep: step, hold, openRequests: openRequests.get(chat.id) ?? [],
      pendingPermissions: permissions.get(chat.id) ?? 0, hasOpenProposal: proposals.has(chat.id),
      commanderIsWorking: liveOwner ? liveOwner.isRunning || liveOwner.isQueued : false,
    })
    const last = activity.get(chat.id)
    const summary: ChatSummary = {
      chat, project, stage, waitingOn, lastActivity: later(last ?? chat.updatedAt, chat.createdAt), workers: workersByChat.get(chat.id) ?? [],
      providers: providersOf(modelsByChat.get(chat.id) ?? []),
      isUnread: last ? last > (chat.viewedAt ?? chat.createdAt) : false, costUSD: spend.get(chat.id) ?? 0, latestRun: latest, hold,
      queueEntry: queueEntryOf(chat, live),
    }
    if (chat.closedAt) closed.push(summary)
    else open.push(summary)
  }
  const closedChildren = new Map<number, number>()
  for (const summary of closed) {
    const majorID = summary.chat.majorTaskId
    if (majorID !== undefined && summary.chat.closeReason !== 'dropped') closedChildren.set(majorID, (closedChildren.get(majorID) ?? 0) + 1)
  }
  for (const summary of open) {
    if (summary.chat.isMajorTask) summary.closedChildCount = closedChildren.get(summary.chat.id) ?? 0
  }
  const byKey = (summary: ChatSummary) => `${summary.chat.id}`.padStart(12, '0')
  open.sort((a, b) => b.lastActivity.getTime() - a.lastActivity.getTime() || (byKey(b) > byKey(a) ? 1 : -1))
  closed.sort((a, b) => (b.chat.closedAt?.getTime() ?? 0) - (a.chat.closedAt?.getTime() ?? 0) || b.chat.id - a.chat.id)
  return { open, closed }
}

function isGlobalProject(project: Pick<Project, 'kind'>): boolean {
  return project.kind === 'global'
}

export function visibleProjects(records: Records): Project[] {
  return records.projects.filter((project) => project.isOpen && !isGlobalProject(project))
}

export function withoutGlobal(summaries: ChatSummary[]): ChatSummary[] {
  return summaries.filter((summary) => !isGlobalProject(summary.project))
}

export function ownerKind({ chat, project }: { chat: Chat; project: Project }): AgentKind {
  if (isGlobalProject(project)) return 'general'
  return chat.kind === 'task' ? 'pilot' : 'commander'
}

export function ownerTitle(summary: { chat: Chat; project: Project }): string {
  return KIND_NAMES[ownerKind(summary)]
}

export function generalChat(records: Records): Chat | null {
  const global = records.projects.find(isGlobalProject)
  if (!global) return null
  let current: Chat | null = null
  for (const chat of records.chats) {
    if (chat.projectId !== global.id || chat.kind !== 'chat' || chat.closedAt) continue
    if (!current || chat.id > current.id) current = chat
  }
  return current
}

export type CommanderBadge = 'none' | 'unread' | 'readyToMerge' | 'needsYou'

export function commanderBadge(records: Records, chat: Chat): CommanderBadge {
  const since = chat.viewedAt ?? chat.createdAt
  const unread = records.messages.filter((message) => message.taskId === chat.id && message.kind !== 'user' && message.createdAt > since)
  const states = unread.map((message) => (message.title?.startsWith('task-report:') ? message.title.split(':').at(-1) : null))
  if (unread.some((message) => mergeReportState(message.title) === 'needs-user')) return 'needsYou'
  if (states.some((state) => state === 'needs-you' || state === 'failed')) return 'needsYou'
  if (states.includes('ready-to-merge')) return 'readyToMerge'
  return unread.length > 0 ? 'unread' : 'none'
}

export function mergeReportState(title: string | null | undefined): MergeReportState | null {
  const parts = title?.split(':') ?? []
  if (parts.length !== 3 || parts[0] !== MERGE_REPORT_MARKER || !/^\d+$/.test(parts[1])) return null
  return (['resolved', 'blocked', 'needs-user'] as const).find((state) => state === parts[2]) ?? null
}

export function projectLabel(summary: Pick<ChatSummary, 'project'>): string {
  return isGlobalProject(summary.project) ? 'All projects' : summary.project.name
}

export function filterChats(summaries: ChatSummary[], projectID: number | null, search: string): ChatSummary[] {
  const query = search.trim().toLowerCase()
  return summaries.filter((summary) => {
    if (projectID !== null && summary.project.id !== projectID) return false
    if (!query) return true
    return summary.chat.title.toLowerCase().includes(query) || summary.project.name.toLowerCase().includes(query)
  })
}

export interface SidebarItem {
  chat: Chat
  stage: ChatStage
  lastActivity: Date
  queueEntry?: MergeQueueEntry | null
  closedChildCount?: number
  majorTask?: MajorTaskGroup<SidebarItem>
}

const MAJOR_STAGE_PRIORITY: ChatStage[] = ['stuck', 'needsYou', 'readyToMerge', 'building', 'inReview', 'queuedToMerge', 'waiting', 'idle']

export function combinedMajorStage(childStages: ChatStage[], hasResolvedChildren: boolean): ChatStage {
  const worst = MAJOR_STAGE_PRIORITY.find((stage) => childStages.includes(stage))
  if (worst) return worst
  return childStages.length > 0 || hasResolvedChildren ? 'finished' : 'idle'
}

export function majorProgressLabel(group: Pick<MajorTaskGroup<unknown>, 'resolved' | 'total'>): string {
  return `${group.resolved}/${group.total} merged`
}

export function nestUnderMajorTasks<T extends SidebarItem>(items: T[]): T[] {
  const majorIDs = new Set(items.filter((item) => item.chat.isMajorTask).map((item) => item.chat.id))
  const isNested = (item: T) => item.chat.majorTaskId !== undefined && majorIDs.has(item.chat.majorTaskId)
  const childrenOf = new Map<number, T[]>()
  for (const item of items.filter(isNested)) {
    const majorID = item.chat.majorTaskId!
    childrenOf.set(majorID, [...(childrenOf.get(majorID) ?? []), item])
  }
  return items.filter((item) => !isNested(item)).map((item) => {
    if (!item.chat.isMajorTask) return item
    const children = (childrenOf.get(item.chat.id) ?? []).sort((left, right) => left.chat.id - right.chat.id)
    const closedCount = item.closedChildCount ?? 0
    const resolvedOpen = children.filter((child) => child.stage === 'finished' || child.stage === 'done').length
    const group: MajorTaskGroup<SidebarItem> = { children, resolved: resolvedOpen + closedCount, total: children.length + closedCount }
    const stage = children.length + closedCount === 0 ? item.stage : combinedMajorStage(children.map((child) => child.stage), closedCount > 0)
    return { ...item, stage, majorTask: group } as T
  })
}

export interface ProjectEntry<T extends SidebarItem = ChatSummary> {
  project: Project
  projectId: number
  commander: T | null
  needsYouCount: number
  runningCount: number
  queuedCount: number
  rank: 0 | 1
  lastActivity: Date
  queued: T[]
  ready: T[]
  chats: T[]
}

export function projectMergeGroups<T extends SidebarItem>(items: T[]): { queued: T[]; ready: T[]; rest: T[] } {
  const tasks = items.map((item, offset) => ({ item, offset })).filter(({ item }) => item.chat.kind === 'task')
  const queued = tasks
    .filter(({ item }) => isInMergeQueue(item.queueEntry))
    .sort((left, right) => left.item.queueEntry!.position - right.item.queueEntry!.position || left.offset - right.offset)
    .map(({ item }) => item)
  const ready = tasks
    .filter(({ item }) => !isInMergeQueue(item.queueEntry) && item.stage === 'readyToMerge')
    .sort((left, right) => right.item.lastActivity.getTime() - left.item.lastActivity.getTime() || left.offset - right.offset)
    .map(({ item }) => item)
  const taken = new Set<T>([...queued, ...ready])
  return { queued, ready, rest: items.filter((item) => !taken.has(item)) }
}

export interface ProjectSidebar<T extends SidebarItem = ChatSummary> {
  projects: ProjectEntry<T>[]
  needsYouTotal: number
}

export function compareProjectEntries(left: ProjectEntry<SidebarItem>, right: ProjectEntry<SidebarItem>): number {
  if (left.rank !== right.rank) return left.rank - right.rank
  const activity = right.lastActivity.getTime() - left.lastActivity.getTime()
  if (activity !== 0) return activity
  return left.project.name.localeCompare(right.project.name, undefined, { sensitivity: 'base' })
}

export function opensByDefault(entry: Pick<ProjectEntry<SidebarItem>, 'rank' | 'runningCount' | 'queuedCount'>): boolean {
  return entry.rank === 0 || entry.runningCount > 0 || entry.queuedCount > 0
}

const TASK_STAGE_ORDER: ChatStage[] = ['needsYou', 'stuck', 'building', 'inReview', 'queuedToMerge', 'waiting', 'idle']

export function projectSections<T extends SidebarItem>(projects: Project[], chats: T[], needsYouOnly: boolean): ProjectSidebar<T> {
  const entries = projects.filter((project) => !isGlobalProject(project)).map((project) => projectEntry(project, nestUnderMajorTasks(chats.filter((item) => item.chat.projectId === project.id))))
  entries.sort(compareProjectEntries)
  const needsYouTotal = entries.reduce((total, entry) => total + entry.needsYouCount, 0)
  if (!needsYouOnly) return { projects: entries, needsYouTotal }
  const shown = entries.filter((entry) => entry.needsYouCount > 0).map((entry) => ({ ...entry, queued: [], ready: [], chats: entry.chats.filter((item) => needsAttention(item.stage)) }))
  return { projects: shown, needsYouTotal }
}

function projectEntry<T extends SidebarItem>(project: Project, items: T[]): ProjectEntry<T> {
  const { queued, ready, rest } = projectMergeGroups(items)
  const commander = items.filter((item) => item.chat.kind === 'chat' && !item.chat.closedAt).reduce<T | null>((best, item) => (!best || item.chat.id > best.chat.id ? item : best), null)
  const active = rest.filter((item) => item.chat.kind === 'task' && TASK_STAGE_ORDER.includes(item.stage))
  active.sort((left, right) => TASK_STAGE_ORDER.indexOf(left.stage) - TASK_STAGE_ORDER.indexOf(right.stage) || right.lastActivity.getTime() - left.lastActivity.getTime())
  const needsYouCount = active.filter((item) => needsAttention(item.stage)).length + (commander && needsAttention(commander.stage) ? 1 : 0)
  const runningCount = active.filter((item) => item.stage === 'building' || item.stage === 'inReview').length + (commander?.stage === 'building' ? 1 : 0)
  const lastActivity = items.reduce((latest, item) => (item.lastActivity > latest ? item.lastActivity : latest), new Date(0))
  const rank = needsYouCount > 0 || ready.length > 0 ? 0 : 1
  return { project, projectId: project.id, commander, needsYouCount, runningCount, queuedCount: queued.length, rank, lastActivity, queued, ready, chats: active }
}

export function historyCounts(summaries: Pick<ChatSummary, 'stage' | 'project'>[]): { finished: number; closed: number } {
  const own = summaries.filter((summary) => !isGlobalProject(summary.project))
  return { finished: own.filter((summary) => summary.stage === 'finished').length, closed: own.filter((summary) => summary.stage === 'done' || summary.stage === 'dropped').length }
}
