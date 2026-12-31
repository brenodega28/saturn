import { create } from 'zustand'
import type { ChatSummary } from './chats'
import { chatOwner, chatSummaries, groupChats, isHiddenAgent, withoutGlobal } from './chats'
import type { Commands, DiffInfo } from './commands'
import { commands } from './commands'
import type { ConnectionBatch, ConnectionStatus } from './connection'
import { CommandError, Connection } from './connection'
import type { MachineSlice } from './fleet'
import { machineName } from './health'
import type { DaemonEvent, DiagnosticsReport, FleetHostStatus, LiveState, MachineApp, MachineDetail, MachineFixID, MergeQueueEntry, PlanLimitAlert, TaskActivityLine, TaskMachine } from './protocol'

type LiveAgentsMap = LiveState['agents']
import { decodeActivityLine, diagnosticsFromEvent, emptyLive, planLimitGuardsFromEvent } from './protocol'
import type { Records, Run } from './records'
import { readRecords, recordIndexes, withFilteredAgents } from './records'
import type { SnapshotReader } from './replica'
import { Replica } from './replica'
import { TOKEN_KEY, readStored, writeStored } from './storage'
import type { Activity, ReviewReady, ThreadItem } from './thread'
import { chatThread, currentActivity, reviewReady } from './thread'

type Drawer = 'none' | 'left' | 'right'
export type DetailsTab = 'task' | 'project' | 'log'

const FLEET_REFRESH_MS = 30000
const MAX_CACHED_DIFFS = 30

interface Session {
  connection: Connection
  replica: Replica
  commands: Commands
}

export type DiffState = { status: 'loading' } | { status: 'ready'; diff: DiffInfo } | { status: 'error'; message: string }

export interface MachineSession extends Session {
  daemonID: string
  primary: boolean
  name: string
  status: ConnectionStatus
  statusDetail?: string
  everOnline: boolean
  offlineSince: Date | null
  live: LiveState
  version: number
  activity: Record<number, TaskActivityLine[]>
  diffs: Record<number, DiffState>
}

export interface MachineView {
  daemonID: string
  primary: boolean
  name: string
  status: ConnectionStatus
  statusDetail?: string
  offlineSince: Date | null
  live: LiveState
}

export interface MachinePlanAlerts {
  daemonID: string
  machine: string
  planAlerts: PlanLimitAlert[]
}

interface SessionOptions {
  url: string
  fleetURL?: (daemonID: string) => string
  token: string
  readSnapshot: SnapshotReader
  socket?: (url: string) => WebSocket
  delays?: number[]
  fleetRefreshMs?: number
}

type MachineState =
  | { status: 'loading' }
  | { status: 'ready'; detail: MachineDetail; topApps?: MachineApp[]; copied?: boolean }
  | { status: 'error'; message: string }

export interface AppState {
  token: string | null
  status: ConnectionStatus
  statusDetail?: string
  everOnline: boolean
  offlineSince: Date | null
  version: number
  live: LiveState
  daemonName: string
  daemonID: string
  sessions: Record<string, MachineSession>
  fleetError: string | null
  chatDaemonID: string | null
  chatID: number | null
  drawer: Drawer
  detailsTab: DetailsTab
  projectFilter: number | null
  search: string
  reviewing: boolean
  reviewFile: string | null
  composing: boolean
  composingProjectID: number | null
  machineOpen: boolean
  machine: MachineState | null
  notice: string | null
  session: Session | null

  setToken: (token: string | null) => void
  connect: (options: SessionOptions) => void
  disconnect: () => void
  refreshFleet: () => Promise<void>
  openChat: (chatID: number, daemonID?: string) => void
  openGeneralChat: () => Promise<void>
  openCommanderChat: (projectID: number, daemonID?: string) => Promise<void>
  setDrawer: (drawer: Drawer) => void
  setDetailsTab: (tab: DetailsTab) => void
  setProjectFilter: (projectID: number | null) => void
  setSearch: (search: string) => void
  setReviewing: (reviewing: boolean, file?: string | null) => void
  setComposing: (composing: boolean, projectID?: number | null, daemonID?: string) => void
  loadDiff: (runID: number, force?: boolean) => void
  loadActivity: (chatID: number) => void
  showNotice: (notice: string | null) => void
  openMachine: () => void
  closeMachine: () => void
  loadMachine: () => Promise<void>
  runDiagnostics: () => Promise<void>
  applyFix: (fixID: MachineFixID) => Promise<void>
  copyReport: () => Promise<void>
  run: <T>(work: (commands: Commands) => Promise<T>, failure: string) => Promise<T | undefined>
  runOn: <T>(daemonID: string | undefined, work: (commands: Commands) => Promise<T>, failure: string) => Promise<T | undefined>
}

let sessionOptions: SessionOptions | null = null
let fleetTimer: ReturnType<typeof setInterval> | null = null

function reportFleetFailure(error: unknown) {
  if (error instanceof CommandError && error.code === 'offline') return
  const message = error instanceof Error ? error.message : String(error)
  console.warn('fleet.list failed', error)
  useApp.setState({ fleetError: `Can’t list fleet machines: ${message}` })
}

function boundedDiffs(diffs: Record<number, DiffState>, runID: number, diff: DiffState): Record<number, DiffState> {
  const next: Record<number, DiffState> = {}
  const keys = Object.keys(diffs)
  const drop = keys.length - (runID in diffs ? MAX_CACHED_DIFFS : MAX_CACHED_DIFFS - 1)
  let skipped = 0
  for (const key of keys) {
    const id = Number(key)
    if (id === runID) continue
    if (skipped < drop) {
      skipped++
      continue
    }
    next[id] = diffs[id]
  }
  next[runID] = diff
  return next
}

function sameNumbers(left: number[] | undefined, right: number[] | undefined): boolean {
  if (left === right) return true
  if (!left || !right || left.length !== right.length) return false
  for (let index = 0; index < left.length; index++) if (left[index] !== right[index]) return false
  return true
}

function sameLiveAgents(left: LiveAgentsMap, right: LiveAgentsMap): boolean {
  if (left === right) return true
  if (left.size !== right.size) return false
  for (const [id, a] of left) {
    const b = right.get(id)
    if (!b || a.isRunning !== b.isRunning || a.isQueued !== b.isQueued || !sameNumbers(a.queuedMessageIds, b.queuedMessageIds)) {
      return false
    }
  }
  return true
}

function sameJSON<T>(left: T, right: T): boolean {
  if (left === right) return true
  if (left === null || right === null || left === undefined || right === undefined) return false
  if (Array.isArray(left) && Array.isArray(right)) {
    if (left.length === 0 && right.length === 0) return true
    if (left.length !== right.length) return false
  }
  return JSON.stringify(left) === JSON.stringify(right)
}

function sameNumberSet(left: Set<number>, right: Set<number>): boolean {
  if (left === right) return true
  if (left.size !== right.size) return false
  for (const value of left) if (!right.has(value)) return false
  return true
}

function mergeLive(prev: LiveState, incoming: LiveState): LiveState {
  const agents = sameLiveAgents(prev.agents, incoming.agents) ? prev.agents : incoming.agents
  const drivingRunIDs = sameNumberSet(prev.drivingRunIDs, incoming.drivingRunIDs) ? prev.drivingRunIDs : incoming.drivingRunIDs
  const waitingForCapacity = sameNumberSet(prev.waitingForCapacity, incoming.waitingForCapacity) ? prev.waitingForCapacity : incoming.waitingForCapacity
  const agyModels = sameJSON(prev.agyModels, incoming.agyModels) ? prev.agyModels : incoming.agyModels
  const providerLimits = sameJSON(prev.providerLimits, incoming.providerLimits) ? prev.providerLimits : incoming.providerLimits
  const claudeModelVersions = sameJSON(prev.claudeModelVersions, incoming.claudeModelVersions) ? prev.claudeModelVersions : incoming.claudeModelVersions
  const mergeQueue = sameJSON(prev.mergeQueue, incoming.mergeQueue) ? prev.mergeQueue : incoming.mergeQueue
  const hostHealth = sameJSON(prev.hostHealth, incoming.hostHealth) ? prev.hostHealth : incoming.hostHealth
  const finishProgress = sameJSON(prev.finishProgress, incoming.finishProgress) ? prev.finishProgress : incoming.finishProgress
  const spend = sameJSON(prev.spend, incoming.spend) ? prev.spend : incoming.spend
  const planLimits = sameJSON(prev.planLimits, incoming.planLimits) ? prev.planLimits : incoming.planLimits
  const planAlerts = sameJSON(prev.planAlerts, incoming.planAlerts) ? prev.planAlerts : incoming.planAlerts
  const planLimitGuards = sameJSON(prev.planLimitGuards, incoming.planLimitGuards) ? prev.planLimitGuards : incoming.planLimitGuards

  if (
    agents === prev.agents &&
    drivingRunIDs === prev.drivingRunIDs &&
    waitingForCapacity === prev.waitingForCapacity &&
    incoming.usageRevision === prev.usageRevision &&
    incoming.hostName === prev.hostName &&
    agyModels === prev.agyModels &&
    incoming.autoFailover === prev.autoFailover &&
    providerLimits === prev.providerLimits &&
    claudeModelVersions === prev.claudeModelVersions &&
    mergeQueue === prev.mergeQueue &&
    hostHealth === prev.hostHealth &&
    finishProgress === prev.finishProgress &&
    spend === prev.spend &&
    planLimits === prev.planLimits &&
    planAlerts === prev.planAlerts &&
    planLimitGuards === prev.planLimitGuards
  ) {
    return prev
  }

  return {
    agents, drivingRunIDs, waitingForCapacity, usageRevision: incoming.usageRevision, hostName: incoming.hostName,
    agyModels, autoFailover: incoming.autoFailover, providerLimits, claudeModelVersions, mergeQueue, hostHealth,
    finishProgress, spend, planLimits, planAlerts, planLimitGuards,
  }
}

export const useApp = create<AppState>((set, get) => ({
  token: readStored(TOKEN_KEY),
  status: 'connecting',
  everOnline: false,
  offlineSince: null,
  version: 0,
  live: emptyLive(),
  daemonName: '',
  daemonID: '',
  sessions: {},
  fleetError: null,
  chatDaemonID: null,
  chatID: null,
  drawer: 'none',
  detailsTab: 'task',
  projectFilter: null,
  search: '',
  reviewing: false,
  reviewFile: null,
  composing: false,
  composingProjectID: null,
  machineOpen: false,
  machine: null,
  notice: null,
  session: null,

  setToken: (token) => {
    writeStored(TOKEN_KEY, token)
    set({ token })
  },

  connect: (options) => {
    get().disconnect()
    sessionOptions = options
    const primary = openSession({ url: options.url, primary: true, daemonID: '', name: '' })
    set({
      sessions: { '': primary }, session: primary, daemonID: '', daemonName: '', status: 'connecting', everOnline: false, offlineSince: null,
      version: 0, live: emptyLive(), chatDaemonID: null, machine: null, fleetError: null,
    })
    primary.connection.start()
    if (options.fleetURL) fleetTimer = setInterval(() => void get().refreshFleet(), options.fleetRefreshMs ?? FLEET_REFRESH_MS)
  },

  disconnect: () => {
    if (fleetTimer) clearInterval(fleetTimer)
    fleetTimer = null
    sessionOptions = null
    for (const session of Object.values(get().sessions)) session.connection.stop()
    set({ session: null, sessions: {} })
  },

  refreshFleet: async () => {
    const options = sessionOptions
    const primary = get().sessions[get().daemonID]
    if (!options?.fleetURL || !primary || !isConnected(primary.status)) return
    let hosts: FleetHostStatus[]
    try {
      hosts = await primary.commands.fleetList()
    } catch (error) {
      if (sessionOptions === options) reportFleetFailure(error)
      return
    }
    if (sessionOptions !== options || !Array.isArray(hosts)) return
    if (get().fleetError) set({ fleetError: null })
    const fleetURL = options.fleetURL
    const primaryID = get().daemonID
    const wanted = new Map(hosts.filter((host) => host.daemon && host.daemon.toLowerCase() !== primaryID.toLowerCase()).map((host) => [host.daemon!, host]))
    const current = get().sessions
    const next: Record<string, MachineSession> = {}
    const started: MachineSession[] = []
    for (const [id, session] of Object.entries(current)) {
      if (session.primary || wanted.has(id)) next[id] = session
      else session.connection.stop()
    }
    for (const [id, host] of wanted) {
      if (next[id]) continue
      const session = openSession({ url: fleetURL(id), primary: false, daemonID: id, name: host.name || host.destination })
      next[id] = session
      started.push(session)
    }
    set((state) => ({ sessions: next, chatDaemonID: state.chatDaemonID && next[state.chatDaemonID] ? state.chatDaemonID : null }))
    for (const session of started) session.connection.start()
  },

  openChat: (chatID, daemonID) => {
    const owner = daemonID === undefined ? get().chatDaemonID : ownerKey(get(), daemonID)
    set({ chatID, chatDaemonID: owner, drawer: 'none', reviewing: false, reviewFile: null, composing: false, composingProjectID: null })
    void selectFocus(get())?.commands.markViewed(chatID).catch(() => undefined)
  },
  openGeneralChat: async () => {
    const primaryID = get().daemonID
    const chat = await get().runOn(primaryID, (commands) => commands.generalChat(), 'Couldn’t open the General chat')
    if (chat) get().openChat(chat.id, primaryID)
  },
  openCommanderChat: async (projectID, daemonID) => {
    const owner = daemonID ?? selectFocusID(get())
    const chat = await get().runOn(owner, (commands) => commands.mainChat(projectID), 'Couldn’t open the Commander chat')
    if (chat) get().openChat(chat.id, owner)
  },
  setDrawer: (drawer) => set({ drawer }),
  setDetailsTab: (detailsTab) => set({ detailsTab }),
  setProjectFilter: (projectFilter) => set({ projectFilter }),
  setSearch: (search) => set({ search }),
  setReviewing: (reviewing, file = null) => set({ reviewing, reviewFile: reviewing ? file : null, drawer: 'none' }),
  setComposing: (composing, projectID = null, daemonID) => set((state) => {
    const owner = daemonID === undefined ? state.chatDaemonID : ownerKey(state, daemonID)
    const moved = owner !== state.chatDaemonID
    return { composing, composingProjectID: composing ? projectID : null, drawer: 'none', chatDaemonID: owner, ...(moved ? { chatID: null } : {}) }
  }),
  showNotice: (notice) => set({ notice }),

  openMachine: () => {
    set({ machineOpen: true, drawer: 'none' })
    void get().loadMachine()
  },
  closeMachine: () => set({ machineOpen: false }),

  loadMachine: async () => {
    const session = get().session
    if (!session) return
    if (!get().machine) set({ machine: { status: 'loading' } })
    try {
      const detail = await session.commands.machineDetail()
      set((state) => ({ machine: { status: 'ready', detail, topApps: state.machine?.status === 'ready' ? state.machine.topApps : undefined } }))
    } catch (error) {
      set((state) => (state.machine?.status === 'ready' ? {} : { machine: { status: 'error', message: (error as Error).message } }))
    }
  },

  runDiagnostics: async () => {
    const report = await get().runOn(get().daemonID, (commands) => commands.runDiagnostics(), 'Couldn’t run diagnostics')
    if (report) applyDiagnostics(report)
  },

  applyFix: async (fixID) => {
    const result = await get().runOn(get().daemonID, (commands) => commands.machineFix(fixID), 'Couldn’t apply the fix')
    if (!result?.topApps) return
    const topApps = result.topApps
    set((state) => (state.machine?.status === 'ready' ? { machine: { ...state.machine, topApps } } : {}))
  },

  copyReport: async () => {
    const report = await get().runOn(get().daemonID, (commands) => commands.machineReport(), 'Couldn’t fetch the report')
    if (!report) return
    try {
      await navigator.clipboard.writeText(report.text)
      set((state) => (state.machine?.status === 'ready' ? { machine: { ...state.machine, copied: true } } : {}))
    } catch {
      set({ notice: 'Couldn’t copy the report' })
    }
  },

  loadDiff: (runID, force = false) => {
    const session = selectFocus(get())
    const current = session?.diffs[runID]
    if (!session || (!force && current && current.status !== 'error')) return
    const { connection } = session
    const setDiff = (diff: DiffState) => patchSession(connection, (entry) => ({ diffs: boundedDiffs(entry.diffs, runID, diff) }))
    setDiff({ status: 'loading' })
    session.commands.diffSummary(runID).then(
      (diff) => setDiff({ status: 'ready', diff }),
      (error: Error) => setDiff({ status: 'error', message: error.message }),
    )
  },

  loadActivity: (chatID) => {
    const session = selectFocus(get())
    const key = `${session?.daemonID}:${chatID}`
    if (!session || loadingActivity.has(key)) return
    loadingActivity.add(key)
    const { connection } = session
    const requested = session.activity[chatID]
    session.commands.activity(chatID).then(
      (lines) => patchSession(connection, (entry) => entry.activity[chatID] !== requested ? {} : { activity: { ...entry.activity, [chatID]: (Array.isArray(lines) ? lines : []).map(decodeActivityLine) } }),
      () => undefined,
    ).finally(() => loadingActivity.delete(key))
  },

  run: (work, failure) => get().runOn(undefined, work, failure),

  runOn: async (daemonID, work, failure) => {
    const state = get()
    const session = daemonID === undefined ? selectFocus(state) : state.sessions[daemonID] ?? null
    if (!session) return undefined
    try {
      return await work(session.commands)
    } catch (error) {
      set({ notice: `${failure}: ${(error as Error).message}` })
      return undefined
    }
  },
}))

const loadingActivity = new Set<string>()

function ownerKey(state: AppState, daemonID: string): string | null {
  return daemonID === state.daemonID || !state.sessions[daemonID] ? null : daemonID
}

function openSession(seed: { url: string; primary: boolean; daemonID: string; name: string }): MachineSession {
  const options = sessionOptions!
  const replica = new Replica(options.readSnapshot)
  const connection: Connection = new Connection({
    url: seed.url,
    token: options.token,
    replica,
    socket: options.socket,
    delays: options.delays,
    onStatus: (status, detail) => {
      let cameConnected = false
      patchSession(connection, (entry) => {
        cameConnected = isConnected(status) && !isConnected(entry.status)
        return {
          status, statusDetail: detail, everOnline: entry.everOnline || status === 'online',
          offlineSince: status === 'online' ? null : entry.offlineSince ?? (entry.status === 'online' || (!entry.primary && status === 'offline') ? new Date() : null),
        }
      })
      if (!seed.primary) return
      if (status === 'unauthorized') useApp.getState().setToken(null)
      if (cameConnected) void useApp.getState().refreshFleet()
    },
    onBatch: (batch: ConnectionBatch) => {
      let cameConnected = false
      patchSession(connection, (entry) => {
        const patch: Partial<MachineSession> = {}
        if (batch.replicaChanged) patch.version = replica.version
        if (batch.live) {
          const merged = mergeLive(entry.live, batch.live)
          if (merged !== entry.live) patch.live = merged
        }
        if (batch.online) {
          cameConnected = !isConnected(entry.status)
          patch.status = 'online'
          patch.statusDetail = undefined
          patch.everOnline = true
          patch.offlineSince = null
        }
        return patch
      })
      if (seed.primary && cameConnected) void useApp.getState().refreshFleet()
    },
    onWelcome: (welcome) => patchSession(connection, (entry) => ({
      daemonID: entry.primary ? welcome.daemon.id : entry.daemonID, name: welcome.daemon.name || entry.name, activity: {},
    })),
    onEvent: (event) => receiveEvent(connection, event),
  })
  return {
    connection, replica, commands: commands(connection), daemonID: seed.daemonID, primary: seed.primary, name: seed.name,
    status: 'connecting', everOnline: false, offlineSince: null, live: emptyLive(), version: 0, activity: {}, diffs: {},
  }
}

function isConnected(status: ConnectionStatus): boolean {
  return status === 'syncing' || status === 'online'
}

function patchSession(connection: Connection, patch: Partial<MachineSession> | ((entry: MachineSession) => Partial<MachineSession>)) {
  useApp.setState((state) => {
    const entry = Object.values(state.sessions).find((candidate) => candidate.connection === connection)
    if (!entry) return {}
    const delta = typeof patch === 'function' ? patch(entry) : patch
    if (Object.keys(delta).length === 0) return {}
    const next = { ...entry, ...delta }
    const sessions = { ...state.sessions }
    if (next.daemonID !== entry.daemonID) delete sessions[entry.daemonID]
    sessions[next.daemonID] = next
    if (!next.primary) return { sessions }
    return {
      sessions, session: next, status: next.status, statusDetail: next.statusDetail, everOnline: next.everOnline, offlineSince: next.offlineSince,
      live: next.live, version: next.version, daemonID: next.daemonID, daemonName: next.name,
    }
  })
}

function applyDiagnostics(report: DiagnosticsReport) {
  useApp.setState((state) => {
    if (state.machine?.status !== 'ready') return {}
    return { machine: { ...state.machine, detail: { ...state.machine.detail, diagnostics: report }, copied: report.state === 'running' ? false : state.machine.copied } }
  })
}

function receiveEvent(connection: Connection, event: DaemonEvent) {
  const report = diagnosticsFromEvent(event)
  if (report) {
    if (useApp.getState().session?.connection === connection) applyDiagnostics(report)
    return
  }
  const guards = planLimitGuardsFromEvent(event)
  if (guards) {
    patchSession(connection, (entry) => ({ live: { ...entry.live, planLimitGuards: guards } }))
    return
  }
  if (!('taskActivity' in event)) return
  const { taskId, lines } = event.taskActivity
  patchSession(connection, (entry) => ({ activity: { ...entry.activity, [taskId]: lines.map(decodeActivityLine) } }))
}

export function selectFocus(state: AppState): MachineSession | null {
  return (state.chatDaemonID !== null ? state.sessions[state.chatDaemonID] : undefined) ?? state.sessions[state.daemonID] ?? null
}

function selectFocusID(state: AppState): string {
  return selectFocus(state)?.daemonID ?? state.daemonID
}

export function selectSession(state: AppState, daemonID: string | undefined): MachineSession | null {
  return (daemonID !== undefined ? state.sessions[daemonID] : undefined) ?? state.sessions[state.daemonID] ?? null
}

export function selectLive(state: AppState): LiveState {
  const focus = selectFocus(state)
  return focus && !focus.primary ? focus.live : state.live
}

export function selectActivity(state: AppState): Record<number, TaskActivityLine[]> {
  return selectFocus(state)?.activity ?? {}
}

export function selectDiff(state: AppState, runID: number): DiffState | undefined {
  return selectFocus(state)?.diffs[runID]
}

export function selectFocusOffline(state: AppState): boolean {
  const focus = selectFocus(state)
  return !!focus && !focus.primary && isOffline(focus.status)
}

export function selectShowOffline(state: AppState): boolean {
  const focus = selectFocus(state)
  return !!focus && (focus.primary ? state.everOnline && state.status !== 'online' : focus.status !== 'online' && (focus.everOnline || isOffline(focus.status)))
}

export function isOffline(status: ConnectionStatus): boolean {
  return status === 'offline' || status === 'unauthorized' || status === 'refused'
}

export function viewName(view: Pick<MachineView, 'live' | 'name'>): string {
  return machineName(view.live.hostName, view.name)
}

let viewsCache: { key: unknown[]; views: MachineView[] } | null = null

export function selectMachines(state: AppState): MachineView[] {
  const fleet = Object.values(state.sessions).filter((session) => !session.primary)
  const key = [state.daemonID, state.daemonName, state.status, state.statusDetail, state.offlineSince, state.live, ...fleet]
  if (viewsCache && viewsCache.key.length === key.length && viewsCache.key.every((item, index) => item === key[index])) return viewsCache.views
  const primary: MachineView = {
    daemonID: state.daemonID, primary: true, name: state.daemonName, status: state.status, statusDetail: state.statusDetail, offlineSince: state.offlineSince, live: state.live,
  }
  const others = fleet.map((session): MachineView => ({
    daemonID: session.daemonID, primary: false, name: session.name, status: session.status, statusDetail: session.statusDetail, offlineSince: session.offlineSince, live: session.live,
  })).sort((left, right) => viewName(left).localeCompare(viewName(right)))
  const views = [primary, ...others]
  viewsCache = { key, views }
  return views
}

let alertsCache: { key: unknown[]; value: MachinePlanAlerts[] } | null = null

export function selectMachinePlanAlerts(state: AppState): MachinePlanAlerts[] {
  const fleet = selectFleetSessions(state)
  const primaryMachine = machineName(state.live.hostName, state.daemonName)
  const key: unknown[] = [state.daemonID, primaryMachine, state.live.planAlerts]
  for (const session of fleet) key.push(session.daemonID, viewName(session), session.live.planAlerts)
  if (alertsCache && alertsCache.key.length === key.length && alertsCache.key.every((item, index) => item === key[index])) {
    return alertsCache.value
  }
  const value: MachinePlanAlerts[] = [
    { daemonID: state.daemonID, machine: primaryMachine, planAlerts: state.live.planAlerts },
    ...fleet.map((session) => ({ daemonID: session.daemonID, machine: viewName(session), planAlerts: session.live.planAlerts })),
  ]
  alertsCache = { key, value }
  return value
}

const emptyReplica = new Replica(async () => new Map())
const recordsCache = new WeakMap<Replica, { version: number; snapshotVersion: number; records: Records }>()

function sessionRecords(session: Pick<MachineSession, 'replica' | 'version'> | null): Records {
  const replica = session?.replica ?? emptyReplica
  const version = session?.version ?? 0
  const cached = recordsCache.get(replica)
  if (cached && cached.version === version && cached.snapshotVersion === replica.snapshotVersion) return cached.records
  const records = withFilteredAgents(readRecords(replica), (agent) => !isHiddenAgent(agent))
  recordsCache.set(replica, { version, snapshotVersion: replica.snapshotVersion, records })
  return records
}

export function selectRecords(state: AppState): Records {
  const focus = selectFocus(state)
  return sessionRecords(focus && focus.primary ? { replica: focus.replica, version: state.version } : focus)
}

export function selectPrimaryRecords(state: AppState): Records {
  const primary = selectSession(state, state.daemonID)
  return sessionRecords(primary ? { replica: primary.replica, version: state.version } : null)
}

export function selectRunById(state: AppState, runID: number | null): Run | undefined {
  if (runID === null) return undefined
  return recordIndexes(selectRecords(state)).runById.get(runID)
}

type Summaries = { open: ChatSummary[]; closed: ChatSummary[] }
interface SummaryCacheEntry {
  agents: LiveAgentsMap
  mergeQueue: MergeQueueEntry[]
  daemonID: string
  machine?: string
  machineNamesKey: string
  value: Summaries
}
const summaryCache = new WeakMap<Records, SummaryCacheEntry>()
const lastSummariesByDaemon = new Map<string, Map<number, ChatSummary>>()

function sameStringArray(left: string[], right: string[]): boolean {
  if (left === right) return true
  if (left.length !== right.length) return false
  for (let index = 0; index < left.length; index++) if (left[index] !== right[index]) return false
  return true
}

function sameSummary(left: ChatSummary, right: ChatSummary): boolean {
  return (
    left.chat === right.chat &&
    left.project === right.project &&
    left.stage === right.stage &&
    left.lastActivity.getTime() === right.lastActivity.getTime() &&
    left.workers === right.workers &&
    left.providers === right.providers &&
    left.isUnread === right.isUnread &&
    left.costUSD === right.costUSD &&
    left.latestRun === right.latestRun &&
    left.hold === right.hold &&
    left.queueEntry === right.queueEntry &&
    left.daemonID === right.daemonID &&
    left.machine === right.machine &&
    left.closedChildCount === right.closedChildCount &&
    left.taskMachine?.daemonID === right.taskMachine?.daemonID &&
    left.taskMachine?.name === right.taskMachine?.name &&
    sameStringArray(left.waitingOn, right.waitingOn)
  )
}

function machineNamesKey(views: MachineView[]): string {
  let key = ''
  for (const view of views) key += `${view.daemonID}=${viewName(view)}\0`
  return key
}

function tagged(records: Records, live: LiveState, daemonID: string, views: MachineView[], machine?: string): Summaries {
  const namesKey = machineNamesKey(views)
  const cached = summaryCache.get(records)
  if (
    cached &&
    cached.agents === live.agents &&
    cached.mergeQueue === live.mergeQueue &&
    cached.daemonID === daemonID &&
    cached.machine === machine &&
    cached.machineNamesKey === namesKey
  ) {
    return cached.value
  }
  const raw = chatSummaries(records, live)
  const nameByDaemon = new Map<string, string>()
  for (const view of views) nameByDaemon.set(view.daemonID, viewName(view))
  const prevById = lastSummariesByDaemon.get(daemonID)
  const nextById = new Map<number, ChatSummary>()
  const taskMachine = (summary: ChatSummary): TaskMachine | undefined => {
    const id = summary.chat.machineDaemonId
    const resolved = id ? nameByDaemon.get(id) : undefined
    if (id && resolved) return { daemonID: id, name: resolved }
    return machine && summary.chat.kind === 'task' ? { daemonID, name: machine } : undefined
  }
  const tag = (summary: ChatSummary): ChatSummary => {
    const tm = taskMachine(summary)
    const candidate: ChatSummary = { ...summary, daemonID, ...(machine ? { machine } : {}), ...(tm ? { taskMachine: tm } : {}) }
    const prev = prevById?.get(candidate.chat.id)
    const stable = prev && sameSummary(prev, candidate) ? prev : candidate
    nextById.set(stable.chat.id, stable)
    return stable
  }
  const value = { open: raw.open.map(tag), closed: raw.closed.map(tag) }
  lastSummariesByDaemon.set(daemonID, nextById)
  summaryCache.set(records, { agents: live.agents, mergeQueue: live.mergeQueue, daemonID, machine, machineNamesKey: namesKey, value })
  return value
}

function sessionSummaries(state: AppState, session: MachineSession | null): Summaries {
  const views = selectMachines(state)
  if (!session || session.primary) {
    const records = sessionRecords(session ? { replica: session.replica, version: state.version } : null)
    return tagged(records, state.live, state.daemonID, views)
  }
  return tagged(sessionRecords(session), session.live, session.daemonID, views, viewName(session))
}

export function selectSummaries(state: AppState): Summaries {
  return sessionSummaries(state, selectFocus(state))
}

function selectFleetSessions(state: AppState): MachineSession[] {
  return Object.values(state.sessions).filter((session) => !session.primary).sort((left, right) => viewName(left).localeCompare(viewName(right)))
}

let allCache: { parts: Summaries[]; value: Summaries } | null = null

export function selectAllSummaries(state: AppState): Summaries {
  const primary = selectSession(state, state.daemonID)
  const parts = [sessionSummaries(state, primary), ...selectFleetSessions(state).map((session) => sessionSummaries(state, session))]
  if (allCache && allCache.parts.length === parts.length && allCache.parts.every((part, index) => part === parts[index])) return allCache.value
  const value = parts.length === 1 ? parts[0] : {
    open: parts.flatMap((part) => part.open).sort((a, b) => b.lastActivity.getTime() - a.lastActivity.getTime()),
    closed: parts.flatMap((part) => part.closed).sort((a, b) => (b.chat.closedAt?.getTime() ?? 0) - (a.chat.closedAt?.getTime() ?? 0)),
  }
  allCache = { parts, value }
  return value
}

export function selectIsEmpty(state: AppState): boolean {
  const summaries = selectAllSummaries(state)
  return withoutGlobal(summaries.open).length === 0 && withoutGlobal(summaries.closed).length === 0
}

export function isSameChat(left: ChatSummary | null | undefined, right: ChatSummary): boolean {
  return !!left && left.chat.id === right.chat.id && left.daemonID === right.daemonID
}

export function selectCurrent(state: AppState): ChatSummary | null {
  const summaries = selectSummaries(state)
  if (state.chatID !== null) {
    for (const summary of summaries.open) if (summary.chat.id === state.chatID) return summary
    for (const summary of summaries.closed) if (summary.chat.id === state.chatID) return summary
  }
  const open = withoutGlobal(summaries.open)
  const groups = groupChats(open)
  return groups.readyToMerge[0] ?? groups.needsYou[0] ?? open[0] ?? withoutGlobal(summaries.closed)[0] ?? null
}

export function selectAttentionCount(state: AppState): number {
  let count = 0
  for (const summary of selectAllSummaries(state).open) {
    if (summary.project.kind !== 'global' && (summary.stage === 'needsYou' || summary.stage === 'stuck')) count++
  }
  return count
}

let slicesCache: { key: unknown[]; slices: MachineSlice[] } | null = null

export function selectSlices(state: AppState): MachineSlice[] {
  const primary = selectSession(state, state.daemonID)
  const primaryMachine = machineName(state.live.hostName, state.daemonName)
  const primaryRecords = sessionRecords(primary ? { replica: primary.replica, version: state.version } : null)
  const primaryOpen = sessionSummaries(state, primary).open
  const fleet = selectFleetSessions(state)

  const key: unknown[] = [state.daemonID, primaryMachine, primaryRecords, primaryOpen]
  const fleetEntries = fleet.map((session) => {
    const machine = viewName(session)
    const offline = isOffline(session.status)
    const records = sessionRecords(session)
    const open = sessionSummaries(state, session).open
    key.push(session.daemonID, machine, offline, records, open)
    return { daemonID: session.daemonID, machine, primary: false, offline, records, open }
  })

  if (slicesCache && slicesCache.key.length === key.length && slicesCache.key.every((item, index) => item === key[index])) {
    return slicesCache.slices
  }

  const primarySlice: MachineSlice = {
    daemonID: state.daemonID, machine: primaryMachine, primary: true, offline: false,
    records: primaryRecords, open: primaryOpen,
  }
  const slices = [primarySlice, ...fleetEntries]
  slicesCache = { key, slices }
  return slices
}

interface ThreadCacheEntry {
  chatID: number
  skipApprovalID: number | null
  key: unknown[]
  items: ThreadItem[]
}

let threadCache: ThreadCacheEntry | null = null

export function selectChatThread(state: AppState, chatID: number, skipApprovalID: number | null = null): ThreadItem[] {
  const records = selectRecords(state)
  const indexes = recordIndexes(records)
  const lines = selectActivity(state)[chatID]
  const ownMessages = indexes.messagesByTask.get(chatID)
  const ownRequests = indexes.requestsByTask.get(chatID)
  const ownRuns = indexes.runsByTask.get(chatID)
  const clearedAt = indexes.chatById.get(chatID)?.lastClearedAt ?? null
  const children = indexes.childTasksByParent.get(chatID)

  const key: unknown[] = [ownMessages, ownRequests, ownRuns, clearedAt, children, lines]
  if (ownRuns) {
    for (const run of ownRuns) {
      key.push(indexes.stepsByRun.get(run.id), indexes.agentsByRun.get(run.id))
    }
  }
  if (children) {
    for (const child of children) {
      key.push(indexes.requestsByTask.get(child.id), indexes.messagesByTask.get(child.id))
    }
  }

  if (
    threadCache &&
    threadCache.chatID === chatID &&
    threadCache.skipApprovalID === skipApprovalID &&
    threadCache.key.length === key.length &&
    threadCache.key.every((item, index) => item === key[index])
  ) {
    return threadCache.items
  }

  const raw = chatThread(records, chatID, lines)
  const items = skipApprovalID === null
    ? raw
    : raw.filter((item) => !(item.type === 'approval' && item.request.id === skipApprovalID))
  threadCache = { chatID, skipApprovalID, key, items }
  return items
}

let reviewCache: { run: Run | null; hold: ChatSummary['hold']; steps: unknown; value: ReviewReady | null } | null = null

export function selectCurrentReview(state: AppState, summary: ChatSummary | null): ReviewReady | null {
  if (!summary || !summary.latestRun) return null
  const records = selectRecords(state)
  const steps = recordIndexes(records).stepsByRun.get(summary.latestRun.id)
  if (reviewCache && reviewCache.run === summary.latestRun && reviewCache.hold === summary.hold && reviewCache.steps === steps) {
    return reviewCache.value
  }
  const value = reviewReady(records, summary)
  reviewCache = { run: summary.latestRun, hold: summary.hold, steps, value }
  return value
}

export function selectCurrentHasReview(state: AppState): boolean {
  return selectCurrentReview(state, selectCurrent(state)) !== null
}

let activityCache: { chatID: number; owner: unknown; workers: unknown; liveAgents: unknown; lines: unknown; value: Activity | null } | null = null

export function selectCurrentActivity(state: AppState, summary: ChatSummary): Activity | null {
  const records = selectRecords(state)
  const owner = chatOwner(records, summary.chat.id)
  const live = selectLive(state)
  const lines = selectActivity(state)[summary.chat.id]
  if (
    activityCache &&
    activityCache.chatID === summary.chat.id &&
    activityCache.owner === owner &&
    activityCache.workers === summary.workers &&
    activityCache.liveAgents === live.agents &&
    activityCache.lines === lines
  ) {
    return activityCache.value
  }
  const value = currentActivity(records, summary, live, lines)
  activityCache = { chatID: summary.chat.id, owner, workers: summary.workers, liveAgents: live.agents, lines, value }
  return value
}

const EMPTY_QUEUED = new Set<number>()
let queuedCache: { ids: number[] | undefined; set: Set<number> } | null = null

export function selectQueuedMessageIDs(state: AppState, chatID: number): Set<number> {
  const owner = chatOwner(selectRecords(state), chatID)
  const ids = owner ? selectLive(state).agents.get(owner.id)?.queuedMessageIds : undefined
  if (!ids || ids.length === 0) return EMPTY_QUEUED
  if (queuedCache && queuedCache.ids === ids) return queuedCache.set
  const set = new Set(ids)
  queuedCache = { ids, set }
  return set
}
