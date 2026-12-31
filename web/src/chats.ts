import type { AgentProvider, LiveState, MergeQueueEntry, MergeReportState, TaskMachine } from './protocol'
import { providersOf } from './providers'
import { MERGE_QUEUE_GROUP_STATES, MERGE_REPORT_MARKER } from './protocol'
import type { Agent, AgentKind, Chat, ChatRequest, PipelineStep, Project, Records, Run, RunHold, UsageEntry } from './records'
import { agentKind, isActiveRun, KIND_NAMES, ownsChat, recordIndexes, runHold, runPipeline } from './records'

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

const EMPTY_STRINGS: string[] = []
const EMPTY_AGENTS: Agent[] = []
const EMPTY_PROVIDERS: AgentProvider[] = []

function waitingOnFromIndex(chat: Pick<Chat, 'dependsOnTaskIds'>, titles: Map<number, string>, merged: Set<number>): string[] {
  const deps = chat.dependsOnTaskIds
  if (!deps || deps.length === 0) return EMPTY_STRINGS
  let result: string[] | null = null
  for (const id of deps) {
    if (!titles.has(id) || merged.has(id)) continue
    result ??= []
    result.push(titles.get(id) || 'Untitled task')
  }
  return result ?? EMPTY_STRINGS
}

export function waitingOnTitles(chat: Pick<Chat, 'dependsOnTaskIds'>, chats: Chat[], runs: Pick<Run, 'taskId' | 'mergedAt'>[]): string[] {
  if (!chat.dependsOnTaskIds?.length) return []
  const merged = new Set<number>()
  for (const run of runs) if (run.mergedAt) merged.add(run.taskId)
  const titles = new Map<number, string>()
  for (const candidate of chats) titles.set(candidate.id, candidate.title)
  const result = waitingOnFromIndex(chat, titles, merged)
  return result.length === 0 ? [] : result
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
  const requests = facts.openRequests ?? EMPTY_STRINGS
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

function later(left: Date | undefined | null, right: Date | null): Date | undefined {
  if (!right) return left ?? undefined
  return left && left > right ? left : right
}

function pushTo<K, V>(map: Map<K, V[]>, key: K, value: V): void {
  const existing = map.get(key)
  if (existing) existing.push(value)
  else map.set(key, [value])
}

interface SpendCacheEntry {
  runs: Run[]
  agents: Agent[]
  spend: Map<number, number>
}

const spendCache = new WeakMap<UsageEntry[], SpendCacheEntry>()

function chatSpend(records: Records): Map<number, number> {
  const cached = spendCache.get(records.usage)
  if (cached && cached.runs === records.runs && cached.agents === records.agents) return cached.spend
  const indexes = recordIndexes(records)
  const runs = indexes.runById
  const agents = indexes.agentById
  const spend = new Map<number, number>()
  for (const entry of records.usage) {
    const run = entry.runId !== null ? runs.get(entry.runId) : undefined
    const agent = entry.agentId !== null ? agents.get(entry.agentId) : undefined
    const agentRun = agent?.runId !== null && agent?.runId !== undefined ? runs.get(agent.runId) : undefined
    const chatID = run?.taskId ?? agent?.taskId ?? agentRun?.taskId
    if (chatID === undefined || chatID === null) continue
    spend.set(chatID, (spend.get(chatID) ?? 0) + entry.costUSD)
  }
  spendCache.set(records.usage, { runs: records.runs, agents: records.agents, spend })
  return spend
}

interface RunMeta {
  latestByChat: Map<number, Run>
  chatOfRun: Map<number, number>
  mergedTasks: Set<number>
  runActivity: Map<number, Date>
}

const runMetaCache = new WeakMap<Run[], RunMeta>()

function getRunMeta(runs: Run[]): RunMeta {
  const cached = runMetaCache.get(runs)
  if (cached) return cached
  const latestByChat = new Map<number, Run>()
  const chatOfRun = new Map<number, number>()
  const mergedTasks = new Set<number>()
  const runActivity = new Map<number, Date>()
  for (const run of runs) {
    chatOfRun.set(run.id, run.taskId)
    if (run.mergedAt) mergedTasks.add(run.taskId)
    const current = latestByChat.get(run.taskId)
    if (!current || run.startedAt > current.startedAt || (run.startedAt.getTime() === current.startedAt.getTime() && run.id > current.id)) {
      latestByChat.set(run.taskId, run)
    }
    const at = run.endedAt ?? run.startedAt
    const prev = runActivity.get(run.taskId)
    if (!prev || at > prev) runActivity.set(run.taskId, at)
  }
  const meta: RunMeta = { latestByChat, chatOfRun, mergedTasks, runActivity }
  runMetaCache.set(runs, meta)
  return meta
}

interface RequestMeta {
  openByChatAndProject: Map<number, Array<{ projectId: number; kind: string }>>
  hasRequests: Set<number>
  requestActivity: Map<number, Date>
}

const requestMetaCache = new WeakMap<ChatRequest[], RequestMeta>()

function getRequestMeta(requests: ChatRequest[]): RequestMeta {
  const cached = requestMetaCache.get(requests)
  if (cached) return cached
  const openByChatAndProject = new Map<number, Array<{ projectId: number; kind: string }>>()
  const hasRequests = new Set<number>()
  const requestActivity = new Map<number, Date>()
  for (const request of requests) {
    if (request.taskId === null) continue
    hasRequests.add(request.taskId)
    const prev = requestActivity.get(request.taskId)
    if (!prev || request.createdAt > prev) requestActivity.set(request.taskId, request.createdAt)
    if (request.status === 'open') {
      pushTo(openByChatAndProject, request.taskId, { projectId: request.projectId, kind: request.kind })
    }
  }
  const meta: RequestMeta = { openByChatAndProject, hasRequests, requestActivity }
  requestMetaCache.set(requests, meta)
  return meta
}

interface AgentMeta {
  runs: Run[]
  sorted: Agent[]
  owners: Map<number, Agent>
  workersByChat: Map<number, Agent[]>
  providersByChat: Map<number, AgentProvider[]>
}

const agentMetaCache = new WeakMap<Agent[], AgentMeta>()

function getAgentMeta(agents: Agent[], runs: Run[], chatOfRun: Map<number, number>): AgentMeta {
  const cached = agentMetaCache.get(agents)
  if (cached && cached.runs === runs) return cached
  let sorted = agents
  for (let index = 1; index < agents.length; index++) {
    if (agents[index].id < agents[index - 1].id) {
      sorted = [...agents].sort((a, b) => a.id - b.id)
      break
    }
  }
  const owners = new Map<number, Agent>()
  const workersByChat = new Map<number, Agent[]>()
  const modelsByChat = new Map<number, string[]>()
  for (const agent of sorted) {
    if (agent.taskId !== null && !owners.has(agent.taskId)) owners.set(agent.taskId, agent)
    const chatID = agent.taskId ?? (agent.runId !== null ? chatOfRun.get(agent.runId) : undefined)
    if (chatID === undefined || chatID === null) continue
    if (!ownsChat(agentKind(agent)) && !agent.archivedAt) pushTo(workersByChat, chatID, agent)
    if (agent.model) pushTo(modelsByChat, chatID, agent.model)
  }
  const providersByChat = new Map<number, AgentProvider[]>()
  for (const [chatID, models] of modelsByChat) providersByChat.set(chatID, providersOf(models))
  const meta: AgentMeta = { runs, sorted, owners, workersByChat, providersByChat }
  agentMetaCache.set(agents, meta)
  return meta
}

const chatTitleCache = new WeakMap<Chat[], Map<number, string>>()

function getChatTitleById(chats: Chat[]): Map<number, string> {
  let titles = chatTitleCache.get(chats)
  if (!titles) {
    titles = new Map()
    for (const chat of chats) titles.set(chat.id, chat.title)
    chatTitleCache.set(chats, titles)
  }
  return titles
}

export function chatOwner(records: Records, chatID: number): Agent | undefined {
  return recordIndexes(records).ownerByTask.get(chatID)
}

export function chatOfAgent(records: Records, agent: Agent): number | null {
  if (agent.taskId !== null) return agent.taskId
  if (agent.runId === null) return null
  return recordIndexes(records).runById.get(agent.runId)?.taskId ?? null
}

export function chatSummaries(records: Records, live: Pick<LiveState, 'agents' | 'mergeQueue'>): { open: ChatSummary[]; closed: ChatSummary[] } {
  const projectById = new Map<number, Project>()
  for (const project of records.projects) {
    if (project.isOpen) projectById.set(project.id, project)
  }
  const spend = chatSpend(records)
  const { latestByChat, chatOfRun, mergedTasks, runActivity } = getRunMeta(records.runs)
  const { openByChatAndProject, hasRequests, requestActivity } = getRequestMeta(records.requests)
  const { owners, workersByChat, providersByChat } = getAgentMeta(records.agents, records.runs, chatOfRun)
  const messageStats = recordIndexes(records).messageStatsByTask
  const chatTitleById = getChatTitleById(records.chats)

  let queueByChat: Map<string, MergeQueueEntry> | null = null
  if (live.mergeQueue.length > 0) {
    queueByChat = new Map()
    for (const entry of live.mergeQueue) {
      if (!isInMergeQueue(entry)) continue
      const key = `${entry.projectId}:${entry.taskId}`
      if (!queueByChat.has(key)) queueByChat.set(key, entry)
    }
  }

  const open: ChatSummary[] = []
  const closed: ChatSummary[] = []
  const stageFacts: StageFacts = {}
  for (const chat of records.chats) {
    const project = projectById.get(chat.projectId)
    if (!project) continue
    const latest = latestByChat.get(chat.id) ?? null
    const stats = messageStats.get(chat.id)
    const isGeneralChat = isGlobalProject(project) && chat.kind === 'chat' && !chat.closedAt
    if (!isGeneralChat && !latest && !stats && !hasRequests.has(chat.id)) continue

    const hold = latest ? runHold(latest) : null
    const owner = owners.get(chat.id)
    const liveOwner = owner ? live.agents.get(owner.id) : undefined
    const step = latest?.currentStep ? runPipeline(latest).steps.find((candidate) => candidate.id === latest.currentStep) : undefined
    const waitingOn = waitingOnFromIndex(chat, chatTitleById, mergedTasks)

    const rawOpenReqs = openByChatAndProject.get(chat.id)
    let openRequests = EMPTY_STRINGS
    if (rawOpenReqs) {
      const filtered: string[] = []
      for (const req of rawOpenReqs) if (projectById.has(req.projectId)) filtered.push(req.kind)
      if (filtered.length > 0) openRequests = filtered
    }

    const isClosed = chat.closedAt !== null
    stageFacts.waitingOn = waitingOn
    stageFacts.closeReason = chat.closeReason
    stageFacts.isClosed = isClosed
    stageFacts.isFinished = chat.finishedAt !== null && !isClosed
    stageFacts.latestRun = latest
    stageFacts.currentStep = step
    stageFacts.hold = hold
    stageFacts.openRequests = openRequests
    stageFacts.pendingPermissions = isClosed ? 0 : stats?.pendingPermissions ?? 0
    stageFacts.hasOpenProposal = (stats?.openProposals ?? 0) > 0
    stageFacts.commanderIsWorking = liveOwner ? liveOwner.isRunning || liveOwner.isQueued : false
    const stage = chatStage(stageFacts)

    let last = later(stats?.lastNonUserAt, requestActivity.get(chat.id) ?? null)
    last = later(last, runActivity.get(chat.id) ?? null)

    const rawWorkers = workersByChat.get(chat.id)
    let workers = EMPTY_AGENTS
    if (rawWorkers) {
      let allOpen = true
      for (const worker of rawWorkers) {
        if (!projectById.has(worker.projectId)) {
          allOpen = false
          break
        }
      }
      workers = allOpen ? rawWorkers : rawWorkers.filter((worker) => projectById.has(worker.projectId))
    }

    const summary: ChatSummary = {
      chat,
      project,
      stage,
      waitingOn,
      lastActivity: later(last ?? chat.updatedAt, chat.createdAt) ?? chat.createdAt,
      workers,
      providers: providersByChat.get(chat.id) ?? EMPTY_PROVIDERS,
      isUnread: last ? last > (chat.viewedAt ?? chat.createdAt) : false,
      costUSD: spend.get(chat.id) ?? 0,
      latestRun: latest,
      hold,
      queueEntry: queueByChat && chat.kind === 'task' ? queueByChat.get(`${chat.projectId}:${chat.id}`) ?? null : null,
    }
    if (isClosed) closed.push(summary)
    else open.push(summary)
  }

  let closedChildren: Map<number, number> | null = null
  for (const summary of closed) {
    const majorID = summary.chat.majorTaskId
    if (majorID !== undefined && summary.chat.closeReason !== 'dropped') {
      closedChildren ??= new Map()
      closedChildren.set(majorID, (closedChildren.get(majorID) ?? 0) + 1)
    }
  }
  if (closedChildren) {
    for (const summary of open) {
      if (summary.chat.isMajorTask) summary.closedChildCount = closedChildren.get(summary.chat.id) ?? 0
    }
  } else {
    for (const summary of open) {
      if (summary.chat.isMajorTask) summary.closedChildCount = 0
    }
  }
  open.sort((a, b) => b.lastActivity.getTime() - a.lastActivity.getTime() || b.chat.id - a.chat.id)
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
  const own = recordIndexes(records).messagesByTask.get(chat.id)
  if (!own || own.length === 0) return 'none'
  let unreadCount = 0
  let ready = false
  for (const message of own) {
    if (message.kind === 'user' || message.createdAt <= since) continue
    unreadCount++
    if (mergeReportState(message.title) === 'needs-user') return 'needsYou'
    const state = message.title?.startsWith('task-report:') ? message.title.split(':').at(-1) : null
    if (state === 'needs-you' || state === 'failed') return 'needsYou'
    if (state === 'ready-to-merge') ready = true
  }
  if (ready) return 'readyToMerge'
  return unreadCount > 0 ? 'unread' : 'none'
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
  if (projectID === null && !query) return summaries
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
  const majorIDs = new Set<number>()
  for (const item of items) if (item.chat.isMajorTask) majorIDs.add(item.chat.id)
  if (majorIDs.size === 0) return items

  const childrenOf = new Map<number, T[]>()
  const topLevel: T[] = []
  for (const item of items) {
    const majorID = item.chat.majorTaskId
    if (majorID !== undefined && majorIDs.has(majorID)) pushTo(childrenOf, majorID, item)
    else topLevel.push(item)
  }

  return topLevel.map((item) => {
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
  const queuedItems: Array<{ item: T; offset: number }> = []
  const readyItems: Array<{ item: T; offset: number }> = []
  const rest: T[] = []
  for (let offset = 0; offset < items.length; offset++) {
    const item = items[offset]
    if (item.chat.kind === 'task' && isInMergeQueue(item.queueEntry)) {
      queuedItems.push({ item, offset })
    } else if (item.chat.kind === 'task' && item.stage === 'readyToMerge') {
      readyItems.push({ item, offset })
    } else {
      rest.push(item)
    }
  }
  queuedItems.sort((left, right) => left.item.queueEntry!.position - right.item.queueEntry!.position || left.offset - right.offset)
  readyItems.sort((left, right) => right.item.lastActivity.getTime() - left.item.lastActivity.getTime() || left.offset - right.offset)
  return {
    queued: queuedItems.map(({ item }) => item),
    ready: readyItems.map(({ item }) => item),
    rest,
  }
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

const TASK_STAGE_RANK: Partial<Record<ChatStage, number>> = {
  needsYou: 0, stuck: 1, building: 2, inReview: 3, queuedToMerge: 4, waiting: 5, idle: 6,
}

export function projectSections<T extends SidebarItem>(projects: Project[], chats: T[], needsYouOnly: boolean): ProjectSidebar<T> {
  const chatsByProject = new Map<number, T[]>()
  for (const item of chats) pushTo(chatsByProject, item.chat.projectId, item)

  const entries: ProjectEntry<T>[] = []
  let needsYouTotal = 0
  for (const project of projects) {
    if (isGlobalProject(project)) continue
    const own = chatsByProject.get(project.id)
    const entry = projectEntry(project, own ? nestUnderMajorTasks(own) : [])
    entries.push(entry)
    needsYouTotal += entry.needsYouCount
  }
  entries.sort(compareProjectEntries)
  if (!needsYouOnly) return { projects: entries, needsYouTotal }
  const shown = entries
    .filter((entry) => entry.needsYouCount > 0)
    .map((entry) => ({ ...entry, queued: [], ready: [], chats: entry.chats.filter((item) => needsAttention(item.stage)) }))
  return { projects: shown, needsYouTotal }
}

function projectEntry<T extends SidebarItem>(project: Project, items: T[]): ProjectEntry<T> {
  const { queued, ready, rest } = projectMergeGroups(items)
  let commander: T | null = null
  let lastActivity = new Date(0)
  for (const item of items) {
    if (item.lastActivity > lastActivity) lastActivity = item.lastActivity
    if (item.chat.kind === 'chat' && !item.chat.closedAt && (!commander || item.chat.id > commander.chat.id)) {
      commander = item
    }
  }
  const active: T[] = []
  let needsYouCount = commander && needsAttention(commander.stage) ? 1 : 0
  let runningCount = commander?.stage === 'building' ? 1 : 0
  for (const item of rest) {
    if (item.chat.kind !== 'task' || TASK_STAGE_RANK[item.stage] === undefined) continue
    active.push(item)
    if (needsAttention(item.stage)) needsYouCount++
    if (item.stage === 'building' || item.stage === 'inReview') runningCount++
  }
  active.sort((left, right) => (TASK_STAGE_RANK[left.stage]! - TASK_STAGE_RANK[right.stage]!) || right.lastActivity.getTime() - left.lastActivity.getTime())
  const rank = needsYouCount > 0 || ready.length > 0 ? 0 : 1
  return { project, projectId: project.id, commander, needsYouCount, runningCount, queuedCount: queued.length, rank, lastActivity, queued, ready, chats: active }
}

export function historyCounts(summaries: Pick<ChatSummary, 'stage' | 'project'>[]): { finished: number; closed: number } {
  let finished = 0
  let closed = 0
  for (const summary of summaries) {
    if (isGlobalProject(summary.project)) continue
    if (summary.stage === 'finished') finished++
    else if (summary.stage === 'done' || summary.stage === 'dropped') closed++
  }
  return { finished, closed }
}
