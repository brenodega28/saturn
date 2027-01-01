import { act, render } from '@testing-library/react'
import { beforeEach, describe, expect, it } from 'vitest'
import type { ChatSummary } from '../src/chats'
import { ProjectRow } from '../src/components/ProjectRow'
import type { MachineProjectEntry } from '../src/fleet'
import type { DBValue, LiveState } from '../src/protocol'
import { emptyLive } from '../src/protocol'
import type { Row, Table } from '../src/replica'
import { Replica } from '../src/replica'
import type { AppState, MachineSession } from '../src/store'
import {
  selectAllSummaries, selectChatThread, selectCurrentActivity, selectCurrentReview, selectMachinePlanAlerts, selectMachines,
  selectQueuedMessageIDs, selectSlices, selectSummaries, useApp,
} from '../src/store'

const COMMANDER = 2
const TASK = 3
const OTHER = 4
const RUN = 1
const OWNER = 10
const WORKER = 11

type Values = Record<string, number | string | null>

const PROJECT = { id: 2, name: 'alpha', path: '/code/alpha', isOpen: 1, settings: '{}', kind: 'project' }

function chat(id: number, extra: Values = {}): Values {
  return { id, projectId: 2, title: `Chat ${id}`, status: 'running', chatModel: 'opus', chatEffort: 'medium', planMode: 'spec', grillLevel: 'default', autoMerge: 0, kind: 'task', isMajorTask: 0, createdAt: 1000, updatedAt: 2000 + id, ...extra }
}

function message(id: number, taskId: number, extra: Values = {}): Values {
  return { id, projectId: 2, taskId, kind: 'user', text: `Message ${id}`, createdAt: 3000 + id, ...extra }
}

function run(extra: Values = {}): Values {
  return { id: RUN, projectId: 2, taskId: TASK, workflow: 'default', currentStep: 'build', status: 'succeeded', startedAt: 2500, endedAt: 2900, title: 'Run', workflowSnapshot: '', engineState: '{}', deliveryBranch: 'saturn/one', baseBranch: 'main', filesChanged: 3, linesChanged: 9, ...extra }
}

function step(id: number): Values {
  return { id, runId: RUN, stepId: `build-${id}`, kind: 'build', status: 'succeeded', startedAt: 2500 + id, endedAt: 2600 + id }
}

function agent(id: number, extra: Values = {}): Values {
  return { id, projectId: 2, name: `Agent ${id}`, role: 'builder', status: 'idle', task: 'Add the menu', model: 'opus', createdAt: 1000, updatedAt: 1000, ...extra }
}

function request(id: number, taskId: number): Values {
  return { id, projectId: 2, taskId, kind: 'approval', title: 'Approve the spec', body: 'Body', status: 'open', questions: '[]', createdAt: 3100 + id }
}

function table(rows: Values[]): Table {
  return new Map(rows.map((row) => [Number(row.id), { ...row, rowid: Number(row.id) } as Row]))
}

function primaryReplica(): Replica {
  const replica = new Replica(async () => new Map())
  replica.applySnapshot(new Map([
    ['project', table([PROJECT])],
    ['task', table([chat(COMMANDER, { kind: 'chat' }), chat(TASK, { parentChatId: COMMANDER }), chat(OTHER)])],
    ['run', table([run()])],
    ['runStep', table([step(1)])],
    ['agent', table([agent(OWNER, { taskId: TASK, role: 'pilot' }), agent(WORKER, { runId: RUN })])],
    ['chatMessage', table([message(1, TASK), message(2, OTHER), message(3, COMMANDER)])],
    ['chatRequest', table([request(1, TASK), request(2, OTHER)])],
  ]), 1)
  return replica
}

function fleetReplica(): Replica {
  const replica = new Replica(async () => new Map())
  replica.applySnapshot(new Map([['project', table([PROJECT])], ['task', table([chat(7)])]]), 1)
  return replica
}

function session(daemonID: string, primary: boolean, replica: Replica): MachineSession {
  return {
    connection: { stop() {}, reconnectNow() {} }, commands: {}, replica, daemonID, primary, name: daemonID, status: 'online',
    everOnline: true, offlineSince: null, live: emptyLive(), version: replica.version, activity: {}, diffs: {},
  } as unknown as MachineSession
}

const state = (): AppState => useApp.getState()

function patchLive(patch: Partial<LiveState>) {
  useApp.setState({ live: { ...state().live, ...patch } })
}

function patchSession(daemonID: string, patch: Partial<MachineSession>) {
  useApp.setState({ sessions: { ...state().sessions, [daemonID]: { ...state().sessions[daemonID], ...patch } } })
}

function encoded(value: number | string | null): DBValue {
  if (value === null) return null
  return typeof value === 'number' ? { i: value } : { t: value }
}

function upsert(tableName: string, row: Values, daemonID = 'd1') {
  const { replica } = state().sessions[daemonID]
  const seq = (replica.seq ?? 0) + 1
  const encodedRow = Object.fromEntries(Object.entries(row).map(([column, value]) => [column, encoded(value)]))
  replica.apply({ seq, changes: [{ seq, table: tableName, op: 'upsert', rowID: Number(row.id), row: encodedRow }] })
  patchSession(daemonID, { version: replica.version })
  if (daemonID === 'd1') useApp.setState({ version: replica.version })
}

function liveAgent(extra: object = {}) {
  return { isRunning: false, isQueued: false, isStopping: false, queuedMessages: [], queuedMessageIds: [], ...extra }
}

function setLiveAgents(agents: Record<number, object>) {
  patchLive({ agents: new Map(Object.entries(agents).map(([id, value]) => [Number(id), value])) as LiveState['agents'] })
}

function taskSummary(): ChatSummary {
  const summary = selectSummaries(state()).open.find((candidate) => candidate.chat.id === TASK)
  if (!summary) throw new Error('the task is not in the open summaries')
  return summary
}

function unrelatedChange() {
  useApp.setState({ reviewFile: `file-${Math.random()}` })
}

type Case = [name: string, change: () => void]

function rebuildsOn<T>(select: () => T, cases: Case[]) {
  it('returns the same value while nothing it depends on changes', () => {
    const before = select()
    expect(select()).toBe(before)
    unrelatedChange()
    expect(select()).toBe(before)
  })

  it.each(cases)('builds a new value when %s', (_name, change) => {
    const before = select()
    change()
    const after = select()
    expect(after).not.toBe(before)
    expect(select()).toBe(after)
  })
}

beforeEach(() => {
  const replica = primaryReplica()
  const primary = session('d1', true, replica)
  useApp.setState({
    daemonID: 'd1', daemonName: 'Studio', status: 'online', statusDetail: undefined, offlineSince: null, live: emptyLive(), version: replica.version,
    chatDaemonID: null, sessions: { d1: primary, d2: session('d2', false, fleetReplica()) },
  })
})

describe('selectMachines', () => {
  rebuildsOn(() => selectMachines(state()), [
    ['the daemon id changes', () => useApp.setState({ daemonID: 'd9' })],
    ['the daemon name changes', () => useApp.setState({ daemonName: 'Laptop' })],
    ['the status changes', () => useApp.setState({ status: 'offline' })],
    ['the status detail changes', () => useApp.setState({ statusDetail: 'Retrying' })],
    ['the offline time changes', () => useApp.setState({ offlineSince: new Date(5) })],
    ['the live state changes', () => patchLive({})],
    ['another machine changes', () => patchSession('d2', { status: 'offline' })],
    ['a machine is added', () => useApp.setState({ sessions: { ...state().sessions, d3: session('d3', false, fleetReplica()) } })],
    ['a machine is removed', () => useApp.setState({ sessions: { d1: state().sessions.d1 } })],
  ])
})

describe('selectMachinePlanAlerts', () => {
  rebuildsOn(() => selectMachinePlanAlerts(state()), [
    ['the daemon id changes', () => useApp.setState({ daemonID: 'd9' })],
    ['the machine is renamed', () => useApp.setState({ daemonName: 'Laptop' })],
    ['its alerts change', () => patchLive({ planAlerts: [] })],
    ['another machine is renamed', () => patchSession('d2', { name: 'Tower' })],
    ['another machine with the same name and alerts takes its place', () => {
      const { d1, d2 } = state().sessions
      useApp.setState({ sessions: { d1, d5: { ...d2, daemonID: 'd5' } } })
    }],
    ['the alerts of another machine change', () => patchSession('d2', { live: { ...emptyLive() } })],
    ['a machine is removed', () => useApp.setState({ sessions: { d1: state().sessions.d1 } })],
  ])

  it('keeps its value when other live fields change', () => {
    const before = selectMachinePlanAlerts(state())
    patchLive({ usageRevision: 9 })
    expect(selectMachinePlanAlerts(state())).toBe(before)
  })
})

describe('selectAllSummaries', () => {
  rebuildsOn(() => selectAllSummaries(state()), [
    ['a chat here changes', () => upsert('task', chat(OTHER, { title: 'Renamed' }))],
    ['a chat on another machine changes', () => upsert('task', chat(7, { title: 'Renamed' }), 'd2')],
    ['a machine is removed', () => useApp.setState({ sessions: { d1: state().sessions.d1 } })],
  ])

  it('is the only machine’s own summaries when there is one', () => {
    useApp.setState({ sessions: { d1: state().sessions.d1 } })
    expect(selectAllSummaries(state())).toBe(selectSummaries(state()))
  })
})

describe('selectSlices', () => {
  rebuildsOn(() => selectSlices(state()), [
    ['the machine is renamed', () => useApp.setState({ daemonName: 'Laptop' })],
    ['a chat here changes', () => upsert('task', chat(OTHER, { title: 'Renamed' }))],
    ['a live agent changes', () => setLiveAgents({ [OWNER]: liveAgent({ isRunning: true }) })],
    ['another machine is renamed', () => patchSession('d2', { name: 'Tower' })],
    ['a live agent on another machine changes', () => patchSession('d2', { live: { ...emptyLive(), agents: new Map() } })],
    ['another machine goes offline', () => patchSession('d2', { status: 'offline' })],
    ['a chat on another machine changes', () => upsert('task', chat(7, { title: 'Renamed' }), 'd2')],
    ['a machine is removed', () => useApp.setState({ sessions: { d1: state().sessions.d1 } })],
  ])

  it('lists this machine first with its own records', () => {
    const [first, second] = selectSlices(state())
    expect(first).toEqual({
      daemonID: 'd1', machine: 'Studio', primary: true, offline: false, records: expect.any(Object), open: selectSummaries(state()).open,
    })
    expect(second).toMatchObject({ daemonID: 'd2', machine: 'd2', primary: false, offline: false })
  })
})

describe('selectChatThread', () => {
  rebuildsOn(() => selectChatThread(state(), TASK), [
    ['it gets a message', () => upsert('chatMessage', message(20, TASK))],
    ['it gets a request', () => upsert('chatRequest', request(20, TASK))],
    ['its run changes', () => upsert('run', run({ costUSD: 2 }))],
    ['its run gets a step', () => upsert('runStep', step(2))],
    ['its run gets a worker', () => upsert('agent', agent(20, { runId: RUN }))],
    ['it is cleared', () => upsert('task', chat(TASK, { parentChatId: COMMANDER, lastClearedAt: 2100 }))],
    ['its activity lines change', () => patchSession('d1', { activity: { [TASK]: [] } })],
  ])

  describe('of a chat with child tasks', () => {
    rebuildsOn(() => selectChatThread(state(), COMMANDER), [
      ['a child task changes', () => upsert('task', chat(TASK, { parentChatId: COMMANDER, title: 'Renamed' }))],
      ['a child task gets a message', () => upsert('chatMessage', message(20, TASK))],
      ['a child task gets a request', () => upsert('chatRequest', request(20, TASK))],
    ])
  })

  it('keeps its value when another chat gets a message', () => {
    const before = selectChatThread(state(), TASK)
    upsert('chatMessage', message(20, OTHER))
    expect(selectChatThread(state(), TASK)).toBe(before)
  })

  it('remembers one chat at a time', () => {
    const before = selectChatThread(state(), TASK)
    expect(selectChatThread(state(), OTHER)).not.toEqual(before)
    const again = selectChatThread(state(), TASK)
    expect(again).not.toBe(before)
    expect(again).toEqual(before)
  })

  it('does not mix up two chats that have nothing in them', () => {
    upsert('task', chat(8))
    upsert('task', chat(9))
    const eighth = selectChatThread(state(), 8)
    expect(selectChatThread(state(), 9)).not.toBe(eighth)
  })

  it('leaves out only the approval it is told to skip', () => {
    const approvals = (skip: number | null) => selectChatThread(state(), TASK, skip).filter((item) => item.type === 'approval').length
    const all = selectChatThread(state(), TASK)
    expect(approvals(null)).toBe(1)
    expect(approvals(1)).toBe(0)
    expect(approvals(2)).toBe(1)
    expect(selectChatThread(state(), TASK)).toEqual(all)
  })
})

describe('selectCurrentReview', () => {
  let summary: ChatSummary

  beforeEach(() => {
    summary = taskSummary()
  })

  rebuildsOn(() => selectCurrentReview(state(), summary), [
    ['the run changes', () => { summary = { ...summary, latestRun: { ...summary.latestRun! } } }],
    ['the hold changes', () => { summary = { ...summary, hold: { reason: 'approval', message: 'Look', requestId: 1 } as unknown as ChatSummary['hold'] } }],
    ['the run gets a step', () => upsert('runStep', step(2))],
  ])

  it('is null without a chat or a run, and leaves the remembered review alone', () => {
    const before = selectCurrentReview(state(), summary)
    expect(before).not.toBeNull()
    expect(selectCurrentReview(state(), null)).toBeNull()
    expect(selectCurrentReview(state(), { ...summary, latestRun: null })).toBeNull()
    expect(selectCurrentReview(state(), summary)).toBe(before)
  })
})

describe('selectCurrentActivity', () => {
  let summary: ChatSummary

  beforeEach(() => {
    setLiveAgents({ [OWNER]: liveAgent({ isRunning: true }) })
    summary = taskSummary()
  })

  rebuildsOn(() => selectCurrentActivity(state(), summary), [
    ['the owner changes', () => upsert('agent', agent(OWNER, { taskId: TASK, role: 'pilot', name: 'Renamed' }))],
    ['the workers change', () => { summary = { ...summary, workers: [...summary.workers] } }],
    ['the live agents change', () => setLiveAgents({ [OWNER]: liveAgent({ isRunning: true }) })],
    ['the activity lines change', () => patchSession('d1', { activity: { [TASK]: [] } })],
  ])

  it('is worked out again for another chat', () => {
    expect(selectCurrentActivity(state(), summary)).not.toBeNull()
    expect(selectCurrentActivity(state(), { ...summary, chat: { ...summary.chat, id: OTHER } })).toBeNull()
  })

  it('does not mix up two chats without an owner that share a worker', () => {
    setLiveAgents({ [WORKER]: liveAgent({ isRunning: true }) })
    const other = { ...summary, chat: { ...summary.chat, id: OTHER } }
    const activity = selectCurrentActivity(state(), other)
    expect(activity?.agent?.id).toBe(WORKER)
    expect(selectCurrentActivity(state(), { ...summary, chat: { ...summary.chat, id: COMMANDER } })).not.toBe(activity)
  })
})

describe('selectQueuedMessageIDs', () => {
  const queue = (queuedMessageIds?: number[]) => setLiveAgents({ [OWNER]: liveAgent({ queuedMessageIds }) })

  beforeEach(() => queue([4, 5]))

  rebuildsOn(() => selectQueuedMessageIDs(state(), TASK), [
    ['the queue changes', () => queue([4])],
    ['an equal list replaces the queue', () => queue([4, 5])],
  ])

  it('holds the queued ids', () => {
    expect(selectQueuedMessageIDs(state(), TASK)).toEqual(new Set([4, 5]))
  })

  it('shares one empty set and leaves the remembered queue alone', () => {
    const before = selectQueuedMessageIDs(state(), TASK)
    const live = state().live
    const none = selectQueuedMessageIDs(state(), OTHER)
    expect(none.size).toBe(0)
    queue([])
    expect(selectQueuedMessageIDs(state(), TASK)).toBe(none)
    queue(undefined)
    expect(selectQueuedMessageIDs(state(), TASK)).toBe(none)
    useApp.setState({ live })
    expect(selectQueuedMessageIDs(state(), TASK)).toBe(before)
  })
})

describe('a summary of a chat that waits on others', () => {
  const waiting = () => selectSummaries(state()).open.find((summary) => summary.chat.id === OTHER)

  beforeEach(() => upsert('task', chat(OTHER, { dependsOnTaskIds: `[${TASK}]` })))

  it('stays the same while the titles it waits on are equal', () => {
    const before = waiting()
    expect(before?.waitingOn).toEqual([`Chat ${TASK}`])
    setLiveAgents({ [WORKER]: liveAgent({ isRunning: true }) })
    expect(waiting()).toBe(before)
  })

  it('is replaced when one of the titles changes', () => {
    const before = waiting()
    upsert('task', chat(TASK, { parentChatId: COMMANDER, title: 'Renamed' }))
    expect(waiting()).not.toBe(before)
    expect(waiting()?.waitingOn).toEqual(['Renamed'])
  })
})

describe('a project row', () => {
  const noop = () => {}

  function entryWith(lists: object): MachineProjectEntry {
    return {
      project: { id: 1, name: 'before', path: '/code/alpha' }, projectId: 1, commander: null, needsYouCount: 0, runningCount: 0, queuedCount: 0, rank: 0,
      lastActivity: new Date(5), queued: [], ready: [], chats: [], daemonID: 'd1', machine: 'Studio', primary: true, offline: false, ...lists,
    } as unknown as MachineProjectEntry
  }

  function nameAfter(change: (entry: MachineProjectEntry) => Partial<MachineProjectEntry>): string | null {
    const [first, second] = [taskSummary(), { ...taskSummary() }]
    const entry = entryWith({ queued: [first], ready: [first], chats: [first, second] })
    const row = (shown: MachineProjectEntry) => <ProjectRow entry={shown} open={false} current={null} onToggle={noop} onOpenCommander={noop} onOpenChat={noop} />
    const view = render(row(entry))
    entry.project.name = 'after'
    view.rerender(row({ ...entry, ...change(entry) }))
    return view.container.querySelector('.project-name')?.textContent ?? null
  }

  it('does not render again for new lists of the same chats', () => {
    expect(nameAfter((entry) => ({ queued: [...entry.queued], ready: [...entry.ready], chats: [...entry.chats] }))).toBe('before')
  })

  it.each(['queued', 'ready', 'chats'] as const)('renders again when %s gets another chat, loses one or replaces one', (list) => {
    expect(nameAfter((entry) => ({ [list]: [...entry[list], entry.chats[1]] }))).toBe('after')
    expect(nameAfter((entry) => ({ [list]: entry[list].slice(1) }))).toBe('after')
    expect(nameAfter((entry) => ({ [list]: [{ ...entry[list][0] }, ...entry[list].slice(1)] }))).toBe('after')
  })

  it('renders again when its chats change order', () => {
    expect(nameAfter((entry) => ({ chats: [...entry.chats].reverse() }))).toBe('after')
  })
})

describe('a component reading them', () => {
  it('renders again only when a value it reads changes', () => {
    let renders = 0
    function Reader() {
      useApp(selectMachines)
      useApp(selectMachinePlanAlerts)
      useApp(selectAllSummaries)
      useApp(selectSlices)
      useApp((current) => selectChatThread(current, TASK))
      renders++
      return null
    }
    render(<Reader />)
    const first = renders
    act(unrelatedChange)
    expect(renders).toBe(first)
    act(() => upsert('chatMessage', message(20, TASK)))
    expect(renders).toBe(first + 1)
  })
})
