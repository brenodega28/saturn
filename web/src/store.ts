import { create } from 'zustand'
import type { ChatGroup, ChatSummary } from './chats'
import { chatSummaries, filterChats, groupChats, isHiddenAgent, withoutGlobal } from './chats'
import type { Commands, DiffInfo } from './commands'
import { commands } from './commands'
import type { ConnectionStatus } from './connection'
import { Connection } from './connection'
import type { DaemonEvent, DiagnosticsReport, LiveState, MachineApp, MachineDetail, MachineFixID, TaskActivityLine } from './protocol'
import { decodeActivityLine, diagnosticsFromEvent, emptyLive } from './protocol'
import type { Records } from './records'
import { readRecords } from './records'
import type { SnapshotReader } from './replica'
import { Replica } from './replica'
import { TOKEN_KEY, readStored, writeStored } from './storage'

export type Drawer = 'none' | 'left' | 'right'
export type DetailsTab = 'task' | 'project' | 'log'

export interface Session {
  connection: Connection
  replica: Replica
  commands: Commands
}

export interface SessionOptions {
  url: string
  token: string
  readSnapshot: SnapshotReader
  socket?: (url: string) => WebSocket
  delays?: number[]
}

export type DiffState = { status: 'loading' } | { status: 'ready'; diff: DiffInfo } | { status: 'error'; message: string }

export type MachineState =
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
  chatID: number | null
  drawer: Drawer
  detailsTab: DetailsTab
  projectFilter: number | null
  search: string
  reviewing: boolean
  composing: boolean
  composingProjectID: number | null
  diffs: Record<number, DiffState>
  activity: Record<number, TaskActivityLine[]>
  machineOpen: boolean
  machine: MachineState | null
  notice: string | null
  session: Session | null

  setToken: (token: string | null) => void
  connect: (options: SessionOptions) => void
  disconnect: () => void
  openChat: (chatID: number) => void
  openGeneralChat: () => Promise<void>
  openCommanderChat: (projectID: number) => Promise<void>
  setDrawer: (drawer: Drawer) => void
  setDetailsTab: (tab: DetailsTab) => void
  setProjectFilter: (projectID: number | null) => void
  setSearch: (search: string) => void
  setReviewing: (reviewing: boolean) => void
  setComposing: (composing: boolean, projectID?: number | null) => void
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
  chatID: null,
  drawer: 'none',
  detailsTab: 'task',
  projectFilter: null,
  search: '',
  reviewing: false,
  composing: false,
  composingProjectID: null,
  diffs: {},
  activity: {},
  machineOpen: false,
  machine: null,
  notice: null,
  session: null,

  setToken: (token) => {
    writeStored(TOKEN_KEY, token)
    set({ token })
  },

  connect: (options) => {
    get().session?.connection.stop()
    const replica = new Replica(options.readSnapshot)
    const connection = new Connection({
      url: options.url,
      token: options.token,
      replica,
      socket: options.socket,
      delays: options.delays,
      onStatus: (status, detail) => {
        set((state) => ({
          status, statusDetail: detail, everOnline: state.everOnline || status === 'online',
          offlineSince: status === 'online' ? null : state.offlineSince ?? (state.status === 'online' ? new Date() : null),
        }))
        if (status === 'unauthorized') get().setToken(null)
      },
      onReplica: () => set({ version: replica.version }),
      onLive: (live) => set({ live }),
      onWelcome: (welcome) => set({ daemonName: welcome.daemon.name, daemonID: welcome.daemon.id, activity: {} }),
      onEvent: (event) => receiveEvent(event),
    })
    set({ session: { connection, replica, commands: commands(connection) }, status: 'connecting', everOnline: false, diffs: {}, activity: {}, machine: null })
    connection.start()
  },

  disconnect: () => {
    get().session?.connection.stop()
    set({ session: null })
  },

  openChat: (chatID) => {
    set({ chatID, drawer: 'none', reviewing: false, composing: false, composingProjectID: null })
    void get().session?.commands.markViewed(chatID).catch(() => undefined)
  },
  openGeneralChat: async () => {
    const chat = await get().run((commands) => commands.generalChat(), 'Couldn’t open the General chat')
    if (chat) get().openChat(chat.id)
  },
  openCommanderChat: async (projectID) => {
    const chat = await get().run((commands) => commands.mainChat(projectID), 'Couldn’t open the Commander chat')
    if (chat) get().openChat(chat.id)
  },
  setDrawer: (drawer) => set({ drawer }),
  setDetailsTab: (detailsTab) => set({ detailsTab }),
  setProjectFilter: (projectFilter) => set({ projectFilter }),
  setSearch: (search) => set({ search }),
  setReviewing: (reviewing) => set({ reviewing, drawer: 'none' }),
  setComposing: (composing, projectID = null) => set({ composing, composingProjectID: composing ? projectID : null, drawer: 'none' }),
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
    const report = await get().run((commands) => commands.runDiagnostics(), 'Couldn’t run diagnostics')
    if (report) applyDiagnostics(report)
  },

  applyFix: async (fixID) => {
    const result = await get().run((commands) => commands.machineFix(fixID), 'Couldn’t apply the fix')
    if (!result?.topApps) return
    const topApps = result.topApps
    set((state) => (state.machine?.status === 'ready' ? { machine: { ...state.machine, topApps } } : {}))
  },

  copyReport: async () => {
    const report = await get().run((commands) => commands.machineReport(), 'Couldn’t fetch the report')
    if (!report) return
    try {
      await navigator.clipboard.writeText(report.text)
      set((state) => (state.machine?.status === 'ready' ? { machine: { ...state.machine, copied: true } } : {}))
    } catch {
      set({ notice: 'Couldn’t copy the report' })
    }
  },

  loadDiff: (runID, force = false) => {
    const session = get().session
    const current = get().diffs[runID]
    if (!session || (!force && current && current.status !== 'error')) return
    set((state) => ({ diffs: { ...state.diffs, [runID]: { status: 'loading' } } }))
    session.commands.diffSummary(runID).then(
      (diff) => set((state) => ({ diffs: { ...state.diffs, [runID]: { status: 'ready', diff } } })),
      (error: Error) => set((state) => ({ diffs: { ...state.diffs, [runID]: { status: 'error', message: error.message } } })),
    )
  },

  loadActivity: (chatID) => {
    const session = get().session
    if (!session || loadingActivity.has(chatID)) return
    loadingActivity.add(chatID)
    session.commands.activity(chatID).then(
      (lines) => set((state) => ({ activity: { ...state.activity, [chatID]: (Array.isArray(lines) ? lines : []).map(decodeActivityLine) } })),
      () => undefined,
    ).finally(() => loadingActivity.delete(chatID))
  },

  run: async (work, failure) => {
    const session = get().session
    if (!session) return undefined
    try {
      return await work(session.commands)
    } catch (error) {
      set({ notice: `${failure}: ${(error as Error).message}` })
      return undefined
    }
  },
}))

const loadingActivity = new Set<number>()

function applyDiagnostics(report: DiagnosticsReport) {
  useApp.setState((state) => {
    if (state.machine?.status !== 'ready') return {}
    return { machine: { ...state.machine, detail: { ...state.machine.detail, diagnostics: report }, copied: report.state === 'running' ? false : state.machine.copied } }
  })
}

function receiveEvent(event: DaemonEvent) {
  const report = diagnosticsFromEvent(event)
  if (report) return applyDiagnostics(report)
  if (!('taskActivity' in event)) return
  const { taskId, lines } = event.taskActivity
  useApp.setState((state) => ({ activity: { ...state.activity, [taskId]: lines.map(decodeActivityLine) } }))
}

let recordsCache: { replica: Replica | null; version: number; records: Records } | null = null

export function selectRecords(state: AppState): Records {
  const replica = state.session?.replica ?? null
  if (recordsCache && recordsCache.replica === replica && recordsCache.version === state.version) return recordsCache.records
  const read = replica ? readRecords(replica) : readRecords(new Replica(async () => new Map()))
  const records = { ...read, agents: read.agents.filter((agent) => !isHiddenAgent(agent)) }
  recordsCache = { replica, version: state.version, records }
  return records
}

let summaryCache: { records: Records; live: LiveState; value: { open: ChatSummary[]; closed: ChatSummary[] } } | null = null

export function selectSummaries(state: AppState): { open: ChatSummary[]; closed: ChatSummary[] } {
  const records = selectRecords(state)
  if (summaryCache && summaryCache.records === records && summaryCache.live === state.live) return summaryCache.value
  const value = chatSummaries(records, state.live)
  summaryCache = { records, live: state.live, value }
  return value
}

export function selectGroups(state: AppState): Record<ChatGroup, ChatSummary[]> {
  const summaries = selectSummaries(state)
  const open = filterChats(withoutGlobal(summaries.open), state.projectFilter, state.search)
  const closed = filterChats(withoutGlobal(summaries.closed), state.projectFilter, state.search)
  const groups = groupChats(open)
  groups.finished = [...groups.finished, ...closed]
  return groups
}

export function selectCurrent(state: AppState): ChatSummary | null {
  const summaries = selectSummaries(state)
  const all = [...summaries.open, ...summaries.closed]
  if (state.chatID !== null) {
    const found = all.find((summary) => summary.chat.id === state.chatID)
    if (found) return found
  }
  const open = withoutGlobal(summaries.open)
  const groups = groupChats(open)
  return groups.readyToMerge[0] ?? groups.needsYou[0] ?? open[0] ?? withoutGlobal(summaries.closed)[0] ?? null
}

export function selectAttentionCount(state: AppState): number {
  return withoutGlobal(selectSummaries(state).open).filter((summary) => summary.stage === 'needsYou' || summary.stage === 'stuck').length
}
