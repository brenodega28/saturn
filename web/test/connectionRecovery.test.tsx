import { act, render, screen } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { Connection } from '../src/connection'
import type { ConnectionStatus } from '../src/connection'
import { TaskPane } from '../src/components/TaskPane'
import { emptyLive } from '../src/protocol'
import { readRecords } from '../src/records'
import type { Row, Tables } from '../src/replica'
import { Replica } from '../src/replica'
import { selectSummaries, useApp } from '../src/store'
import { chatThread } from '../src/thread'

class FakeSocket {
  static opened: FakeSocket[] = []
  readyState = 1
  sent: string[] = []
  onopen: (() => void) | null = null
  onmessage: ((event: { data: string }) => void) | null = null
  onclose: ((event: { code: number; reason: string }) => void) | null = null
  onerror: (() => void) | null = null

  constructor() {
    FakeSocket.opened.push(this)
    queueMicrotask(() => this.onopen?.())
  }

  send(data: string) { this.sent.push(data) }

  close(code = 1000, reason = '') {
    if (this.readyState === 3) return
    this.readyState = 3
    this.onclose?.({ code, reason })
  }

  push(frame: unknown) { this.onmessage?.({ data: JSON.stringify(frame) }) }
}

const welcome = { welcome: { _0: { daemon: { id: 'mac', name: 'Mac' }, protocolVersion: 1 } } }
const begin = { snapshotBegin: { _0: {} } }
const end = (seq: number) => ({ snapshotEnd: { _0: { seq } } })
const change = (seq: number) => ({
  changes: { _0: { seq, changes: [{ seq, table: 'project', op: 'upsert', rowID: seq, row: { id: { i: seq }, name: { t: `p${seq}` } } }] } },
})
const live = {
  live: { _0: { agents: {}, drivingRunIDs: [], waitingForCapacity: [], usageRevision: 1, environment: { hostName: 'mac' }, mcpReady: true, startedAt: '2026-01-01T00:00:00Z' } },
}

const NOW = 1760000000

function taskTables(): Tables {
  const row = (rowid: number, values: Record<string, string | number | null>) => [rowid, { rowid, id: rowid, ...values }] as [number, Row]
  return new Map([
    ['project', new Map([
      row(1, { name: 'General', path: '', isOpen: 1, settings: '{}', kind: 'global' }),
      row(2, { name: 'alpha', path: '/code/alpha', isOpen: 1, settings: '{}', kind: 'project' }),
    ])],
    ['task', new Map([row(3, { projectId: 2, title: 'Long task', status: 'running', kind: 'task', createdAt: NOW - 5000, updatedAt: NOW })])],
    ['run', new Map([row(4, { projectId: 2, taskId: 3, status: 'running', startedAt: NOW - 600, engineState: '{}', costUSD: 0, linesChanged: 1 })])],
    ['chatMessage', new Map([row(5, { projectId: 2, taskId: 3, kind: 'permission', text: 'Run a command?', permissionStatus: null, createdAt: NOW - 100 })])],
  ])
}

function showTask() {
  const replica = new Replica(async () => new Map())
  replica.applySnapshot(taskTables(), 1)
  const shared = { status: 'online' as const, everOnline: true, offlineSince: null, live: emptyLive(), version: replica.version }
  useApp.setState({
    ...shared, daemonID: 'mac', chatID: 3,
    sessions: {
      mac: {
        ...shared, replica, daemonID: 'mac', primary: true, name: 'Mac', activity: {}, diffs: {},
        connection: { stop: () => undefined, reconnectNow: () => undefined } as unknown as Connection,
        commands: { diffSummary: () => new Promise(() => undefined), activity: async () => [], runCriteria: async () => [] } as never,
      },
    },
  })
}

const settle = () => new Promise((resolve) => setTimeout(resolve, 5))

function heldSnapshot() {
  const held: { finish: (tables: Tables) => void; fail: (error: Error) => void } = { finish: () => undefined, fail: () => undefined }
  const read = () => new Promise<Tables>((resolve, reject) => {
    held.finish = resolve
    held.fail = reject
  })
  return { held, read }
}

function openConnection(read: () => Promise<Tables>) {
  FakeSocket.opened = []
  const replica = new Replica(read)
  const welcomes: string[] = []
  const statuses: ConnectionStatus[] = []
  const shown: number[] = []
  const connection = new Connection({
    url: 'ws://saturn.test', token: 't', replica, delays: [0],
    socket: () => new FakeSocket() as unknown as WebSocket,
    onStatus: (status) => statuses.push(status),
    onWelcome: (message) => welcomes.push(message.daemon.id),
    onBatch: (batch) => {
      if (batch.replicaChanged) shown.push(replica.version)
      if (batch.online) statuses.push('online')
    },
  })
  connection.start()
  return { connection, replica, welcomes, statuses, shown }
}

let current: Connection | null = null
afterEach(() => {
  current?.stop()
  current = null
  vi.useRealTimers()
})

describe('connection recovery', () => {
  it('keeps the new connection’s messages when the old one drops while a snapshot is being read', async () => {
    const { held, read } = heldSnapshot()
    const { connection, replica, welcomes, shown } = openConnection(read)
    current = connection
    await settle()
    const first = FakeSocket.opened[0]
    for (const frame of [welcome, begin, end(10)]) first.push(frame)
    await settle()
    first.close(1006)
    await settle()
    const second = FakeSocket.opened[1]
    for (const frame of [welcome, change(11), live]) second.push(frame)
    await settle()
    held.finish(new Map())
    await settle()

    expect(welcomes).toEqual(['mac', 'mac'])
    expect(replica.seq).toBe(11)
    expect(shown.at(-1)).toBe(replica.version)
    expect(connection.status).toBe('online')
  })

  it('shows a snapshot that finishes after its connection dropped, and stays offline', async () => {
    const { held, read } = heldSnapshot()
    const { connection, replica, statuses, shown } = openConnection(read)
    current = connection
    await settle()
    const first = FakeSocket.opened[0]
    for (const frame of [welcome, live, begin, end(10)]) first.push(frame)
    await settle()
    first.close(1006)
    held.finish(new Map())
    await settle()

    expect(replica.seq).toBe(10)
    expect(shown.at(-1)).toBe(replica.version)
    expect(statuses.at(-1)).not.toBe('online')
  })

  it('shows the changes that arrived before a message it could not read', async () => {
    const { connection, replica, shown } = openConnection(async () => new Map())
    current = connection
    await settle()
    const first = FakeSocket.opened[0]
    first.push(change(11))
    first.onmessage?.({ data: '{not json' })
    await settle()

    expect(replica.seq).toBe(11)
    expect(shown.at(-1)).toBe(replica.version)
  })
})

describe('screens fed by the replica', () => {
  it('keeps loaded diffs after a reconnect, so an open review does not go back to loading', async () => {
    FakeSocket.opened = []
    useApp.getState().connect({
      url: 'ws://saturn.test', token: 't', readSnapshot: async () => taskTables(), delays: [0],
      socket: () => new FakeSocket() as unknown as WebSocket,
    })
    await settle()
    for (const frame of [welcome, begin, end(10), live]) FakeSocket.opened[0].push(frame)
    await settle()
    const session = useApp.getState().sessions.mac
    const diff = { status: 'ready' as const, diff: { paths: ['a.ts'], files: [], added: 1, deleted: 0 } }
    useApp.setState((state) => ({ sessions: { ...state.sessions, mac: { ...session, diffs: { 4: diff } } } }))
    FakeSocket.opened[0].close(1006)
    await settle()
    for (const frame of [welcome, change(11), live]) FakeSocket.opened[1].push(frame)
    await settle()

    expect(useApp.getState().sessions.mac.status).toBe('online')
    expect(useApp.getState().sessions.mac.diffs[4]).toEqual(diff)
  })

  it('shows a child task’s permission card that has no recorded status in its Commander chat', () => {
    const tables = taskTables()
    tables.get('task')!.set(2, { rowid: 2, id: 2, projectId: 2, title: 'Commander', status: 'incoming', kind: 'chat', createdAt: NOW - 9000, updatedAt: NOW })
    tables.get('task')!.get(3)!.parentChatId = 2
    const replica = new Replica(async () => new Map())
    replica.applySnapshot(tables, 1)
    const cards = chatThread(readRecords(replica), 2).filter((item) => item.type === 'taskCard')
    expect(cards.map((card) => card.item.type)).toEqual(['permission'])
  })

  it('keeps counting how long a task has been running while nothing else changes', async () => {
    vi.useFakeTimers({ now: NOW * 1000 })
    showTask()
    const summary = selectSummaries(useApp.getState()).open.find((entry) => entry.chat.id === 3)!
    render(<TaskPane summary={summary} />)
    expect(screen.getByText(/^Started .* · 10 min$/)).toBeInTheDocument()
    await act(async () => { await vi.advanceTimersByTimeAsync(120_000) })
    expect(screen.getByText(/^Started .* · 12 min$/)).toBeInTheDocument()
  })
})
