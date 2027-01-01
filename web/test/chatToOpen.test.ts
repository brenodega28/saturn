import { beforeEach, describe, expect, it } from 'vitest'
import type { MergeQueueEntry, MergeQueueState } from '../src/protocol'
import { emptyLive } from '../src/protocol'
import type { Row, Table } from '../src/replica'
import { Replica } from '../src/replica'
import type { MachineSession } from '../src/store'
import { selectCurrent, selectSummaries, useApp } from '../src/store'

type Values = Record<string, number | string | null>

interface Facts {
  chat?: Values
  run?: Values
  request?: string
}

interface Placed {
  id: number
  minute: number
  facts: Facts
}

const PROJECT = 2
const GLOBAL_PROJECT = 1

const STAGES = {
  readyToMerge: { run: { status: 'waitingOnYou', engineState: '{"hold":{"reason":"approval"}}' }, request: 'approval' },
  needsYou: { request: 'question' },
  stuck: { run: { status: 'failed' } },
  queuedToMerge: { run: { status: 'queuedToMerge' } },
  inReview: { run: { status: 'running', currentStep: 'gates' } },
  building: { run: { status: 'running', currentStep: 'build' } },
  waiting: { chat: { dependsOnTaskIds: '[900]' } },
  finished: { run: { status: 'succeeded' } },
  idle: {},
} satisfies Record<string, Facts>

const OPENED_BEFORE_NEWER_CHATS = ['readyToMerge', 'needsYou', 'stuck'] as const
const OPENED_ONLY_WHEN_LATEST = ['queuedToMerge', 'inReview', 'building', 'waiting', 'finished', 'idle'] as const
const HELD_BY_THE_QUEUE: MergeQueueState[] = ['queued', 'merging', 'conflict', 'resolving', 'held', 'failed']

function at(minute: number): string {
  return new Date(Date.UTC(2026, 10, 25, 10, minute)).toISOString()
}

function placed(id: number, stage: keyof typeof STAGES, minute: number, chat: Values = {}): Placed {
  const facts: Facts = STAGES[stage]
  return { id, minute, facts: { ...facts, chat: { ...facts.chat, ...chat } } }
}

function closed(id: number, minute: number, chat: Values = {}): Placed {
  return placed(id, 'idle', minute, { closedAt: at(minute), closeReason: 'done', ...chat })
}

function table(rows: Values[]): Table {
  return new Map(rows.map((row) => [Number(row.id), { ...row, rowid: Number(row.id) } as Row]))
}

function replicaOf(chats: Placed[]): Replica {
  const replica = new Replica(async () => new Map())
  const blocker = { id: 900, projectId: PROJECT, kind: 'task', title: 'Blocker', createdAt: at(0), updatedAt: at(0) }
  replica.applySnapshot(new Map([
    ['project', table([
      { id: GLOBAL_PROJECT, name: 'General', path: '/', isOpen: 1, settings: '{}', kind: 'global' },
      { id: PROJECT, name: 'alpha', path: '/code/alpha', isOpen: 1, settings: '{}', kind: 'project' },
    ])],
    ['task', table([blocker, ...chats.map(({ id, facts }) => ({ id, projectId: PROJECT, kind: 'task', title: `Chat ${id}`, createdAt: at(0), updatedAt: at(0), ...facts.chat }))])],
    ['run', table(chats.flatMap(({ id, facts }) => facts.run ? [{ id, projectId: PROJECT, taskId: id, engineState: '{}', startedAt: at(0), ...facts.run }] : []))],
    ['chatRequest', table(chats.flatMap(({ id, facts }) => facts.request ? [{ id, projectId: PROJECT, taskId: id, kind: facts.request, status: 'open', questions: '[]', createdAt: at(0) }] : []))],
    ['chatMessage', table(chats.map(({ id, minute, facts }) => ({ id, projectId: Number(facts.chat?.projectId ?? PROJECT), taskId: id, kind: 'note', text: 'Note', createdAt: at(minute) })))],
  ]), 1)
  return replica
}

function session(daemonID: string, primary: boolean, chats: Placed[], mergeQueue: MergeQueueEntry[] = []): MachineSession {
  const replica = replicaOf(chats)
  return {
    connection: { stop() {}, reconnectNow() {} }, commands: {}, replica, daemonID, primary, name: daemonID, status: 'online',
    everOnline: true, offlineSince: null, live: { ...emptyLive(), mergeQueue }, version: replica.version, activity: {}, diffs: {},
  } as unknown as MachineSession
}

function show(chats: Placed[], mergeQueue: MergeQueueEntry[] = []) {
  const primary = session('d1', true, chats, mergeQueue)
  useApp.setState({ sessions: { d1: primary }, version: primary.version, live: primary.live })
}

function queued(taskId: number, state: MergeQueueState = 'queued', position = 1, projectId = PROJECT): MergeQueueEntry {
  return { id: taskId, projectId, taskId, runId: taskId, title: `Chat ${taskId}`, state, position, conflictFiles: [] }
}

function openedID(): number | undefined {
  return selectCurrent(useApp.getState())?.chat.id
}

beforeEach(() => {
  useApp.setState({ daemonID: 'd1', daemonName: 'Studio', status: 'online', chatID: null, chatDaemonID: null, sessions: {}, live: emptyLive(), version: 0 })
})

describe('the chat that opens when none is chosen', () => {
  it.each(Object.keys(STAGES) as (keyof typeof STAGES)[])('sets up a chat that really is %s', (stage) => {
    show([placed(10, stage, 5)])
    expect(selectSummaries(useApp.getState()).open.map((summary) => summary.stage)).toEqual([stage])
    expect(openedID()).toBe(10)
  })

  it.each(OPENED_BEFORE_NEWER_CHATS)('opens a chat that is %s before newer chats that are not waiting on you', (stage) => {
    show([placed(10, stage, 1), ...OPENED_ONLY_WHEN_LATEST.map((other, index) => placed(20 + index, other, 10 + index))])
    expect(openedID()).toBe(10)
  })

  it.each(OPENED_ONLY_WHEN_LATEST)('opens a chat that is %s only when it is the latest', (stage) => {
    const others = OPENED_ONLY_WHEN_LATEST.filter((other) => other !== stage).map((other, index) => placed(20 + index, other, 10 + index))
    show([placed(10, stage, 30), ...others])
    expect(openedID()).toBe(10)
    show([placed(10, stage, 1), ...others])
    expect(openedID()).toBe(24)
  })

  it('prefers ready to merge, then needs you, then stuck, however old they are', () => {
    const ready = placed(10, 'readyToMerge', 1)
    const needsYou = placed(11, 'needsYou', 2)
    const stuck = placed(12, 'stuck', 3)
    show([stuck, needsYou, ready])
    expect(openedID()).toBe(10)
    show([stuck, needsYou])
    expect(openedID()).toBe(11)
  })

  it.each(OPENED_BEFORE_NEWER_CHATS)('opens the latest of several chats that are %s, and the higher id on a tie', (stage) => {
    show([placed(10, stage, 4), placed(11, stage, 9), placed(12, stage, 6)])
    expect(openedID()).toBe(11)
    show([placed(12, stage, 9), placed(10, stage, 9), placed(11, stage, 9)])
    expect(openedID()).toBe(12)
  })

  it('opens the latest chat closed when nothing is open, and nothing when there are no chats', () => {
    show([closed(10, 4), closed(11, 9), closed(12, 6)])
    expect(openedID()).toBe(11)
    show([])
    expect(selectCurrent(useApp.getState())).toBeNull()
  })

  it('never picks a chat of the General’s project', () => {
    show([placed(10, 'needsYou', 9, { projectId: GLOBAL_PROJECT }), placed(11, 'idle', 1)])
    expect(openedID()).toBe(11)
    show([placed(10, 'needsYou', 9, { projectId: GLOBAL_PROJECT }), closed(11, 1), closed(12, 5, { projectId: GLOBAL_PROJECT })])
    expect(openedID()).toBe(11)
  })
})

describe('chats in the merge queue', () => {
  it.each(HELD_BY_THE_QUEUE)('skips a chat whose entry is %s while another waits on you', (state) => {
    show([placed(10, 'readyToMerge', 9), placed(11, 'stuck', 1)], [queued(10, state)])
    expect(openedID()).toBe(11)
  })

  it('still opens the latest chat when every chat waiting on you is in the queue', () => {
    const waiting = [placed(10, 'needsYou', 5), placed(11, 'readyToMerge', 9)]
    show([...waiting, placed(12, 'idle', 1)], [queued(10, 'held', 1), queued(11, 'queued', 2)])
    expect(openedID()).toBe(11)
    show([...waiting, placed(12, 'idle', 20)], [queued(10, 'held', 1), queued(11, 'queued', 2)])
    expect(openedID()).toBe(12)
  })

  it('takes a merged entry as out of the queue', () => {
    show([placed(10, 'needsYou', 1), placed(11, 'idle', 9)], [queued(10, 'merged')])
    expect(openedID()).toBe(10)
  })

  it('finds a chat’s entry by task and project, never for a Commander chat', () => {
    const chats = [placed(10, 'needsYou', 1), placed(11, 'needsYou', 2, { kind: 'chat' }), placed(12, 'needsYou', 3)]
    show(chats, [queued(10, 'merged', 1), queued(10, 'queued', 2), queued(11), queued(12, 'queued', 1, GLOBAL_PROJECT)])
    const entries = selectSummaries(useApp.getState()).open.map((summary) => [summary.chat.id, summary.queueEntry?.state ?? null])
    expect(entries).toEqual([[12, null], [11, null], [10, 'queued']])
  })
})

describe('with several machines', () => {
  it('looks only at the machine in focus, with that machine’s own merge queue', () => {
    const primary = session('d1', true, [placed(10, 'readyToMerge', 30)])
    const other = session('d2', false, [placed(10, 'readyToMerge', 9), placed(11, 'stuck', 1), placed(12, 'idle', 5)], [queued(10)])
    useApp.setState({ sessions: { d1: primary, d2: other }, version: primary.version, live: primary.live })
    expect(selectCurrent(useApp.getState())).toMatchObject({ daemonID: 'd1', chat: { id: 10 } })
    useApp.setState({ chatDaemonID: 'd2' })
    expect(selectCurrent(useApp.getState())).toMatchObject({ daemonID: 'd2', chat: { id: 11 } })
  })
})

describe('a chosen chat', () => {
  it('stays open whatever else is waiting, and falls back when it is gone', () => {
    show([placed(10, 'idle', 1), placed(11, 'readyToMerge', 9), closed(12, 3)])
    useApp.setState({ chatID: 10 })
    expect(openedID()).toBe(10)
    useApp.setState({ chatID: 12 })
    expect(openedID()).toBe(12)
    useApp.setState({ chatID: 999 })
    expect(openedID()).toBe(11)
  })
})
