import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react'
import initSqlJs from 'sql.js'
import { describe, expect, it } from 'vitest'
import { App } from '../src/App'
import { chatSummaries, commanderBadge, nestUnderMajorTasks, projectSections, visibleProjects } from '../src/chats'
import { emptyLive } from '../src/protocol'
import type { LiveState } from '../src/protocol'
import { readRecords, recordIndexes } from '../src/records'
import type { Table, Tables } from '../src/replica'
import { Replica } from '../src/replica'
import { ReviewChanges } from '../src/screens/ReviewChanges'
import { sqliteSnapshotReader } from '../src/sqlite'
import { selectAllSummaries, selectChatThread, selectSlices, selectSummaries, useApp } from '../src/store'
import { chatThread } from '../src/thread'

const require = createRequire(import.meta.url)
const wasmBinary = readFileSync(require.resolve('sql.js/dist/sql-wasm.wasm'))
const wasmBuf = wasmBinary.buffer.slice(wasmBinary.byteOffset, wasmBinary.byteOffset + wasmBinary.byteLength) as ArrayBuffer

class FakeSocket {
  static last: FakeSocket | null = null
  readyState = 0
  onopen: (() => void) | null = null
  onmessage: ((event: { data: string }) => void) | null = null
  onclose: ((event: { code: number; reason: string }) => void) | null = null
  onerror: (() => void) | null = null

  constructor(public url: string) {
    FakeSocket.last = this
    queueMicrotask(() => {
      this.readyState = 1
      this.onopen?.()
    })
  }

  send(data: string) {
    try {
      const msg = JSON.parse(data)
      if (msg.command?._0?.id) {
        const id = msg.command._0.id
        const ok = Buffer.from(JSON.stringify([])).toString('base64')
        queueMicrotask(() => this.push({ result: { _0: { id, ok } } }))
      }
    } catch {
      // ignore non-command frames
    }
  }

  close(code = 1000, reason = '') {
    this.readyState = 3
    this.onclose?.({ code, reason })
  }

  push(obj: unknown) {
    this.onmessage?.({ data: JSON.stringify(obj) })
  }
}

function makeBaseTables(messageCount = 10): Tables {
  const now = 1760000000
  const projects: Table = new Map([
    [1, { rowid: 1, id: 1, name: 'General', path: '', host: null, isOpen: 1, settings: '{}', kind: 'global' }],
    [2, { rowid: 2, id: 2, name: 'alpha', path: '/code/alpha', host: null, isOpen: 1, settings: '{}', kind: 'project' }],
    [3, { rowid: 3, id: 3, name: 'beta', path: '/code/beta', host: null, isOpen: 1, settings: '{}', kind: 'project' }],
  ])
  const chats: Table = new Map([
    [1, { rowid: 1, id: 1, projectId: 1, title: 'General', status: 'incoming', closedAt: null, closeReason: null, finishedAt: null, viewedAt: now - 100, chatModel: 'opus', chatEffort: 'medium', planMode: 'spec', grillLevel: 'default', autoMerge: 0, kind: 'chat', parentChatId: null, machineDaemonId: null, dependsOnTaskIds: null, lastClearedAt: null, stoppedAt: null, majorTaskId: null, isMajorTask: 0, createdAt: now - 5000, updatedAt: now - 50 }],
    [2, { rowid: 2, id: 2, projectId: 2, title: 'Commander alpha', status: 'incoming', closedAt: null, closeReason: null, finishedAt: null, viewedAt: now - 100, chatModel: 'opus', chatEffort: 'medium', planMode: 'spec', grillLevel: 'default', autoMerge: 0, kind: 'chat', parentChatId: null, machineDaemonId: null, dependsOnTaskIds: null, lastClearedAt: null, stoppedAt: null, majorTaskId: null, isMajorTask: 0, createdAt: now - 5000, updatedAt: now - 50 }],
    [3, { rowid: 3, id: 3, projectId: 2, title: 'Huge chat', status: 'running', closedAt: null, closeReason: null, finishedAt: null, viewedAt: now - 100, chatModel: 'opus', chatEffort: 'medium', planMode: 'spec', grillLevel: 'default', autoMerge: 0, kind: 'task', parentChatId: 2, machineDaemonId: null, dependsOnTaskIds: null, lastClearedAt: null, stoppedAt: null, majorTaskId: null, isMajorTask: 0, createdAt: now - 5000, updatedAt: now - 10 }],
    [4, { rowid: 4, id: 4, projectId: 3, title: 'Other task', status: 'running', closedAt: null, closeReason: null, finishedAt: null, viewedAt: now - 100, chatModel: 'opus', chatEffort: 'medium', planMode: 'spec', grillLevel: 'default', autoMerge: 0, kind: 'task', parentChatId: null, machineDaemonId: null, dependsOnTaskIds: null, lastClearedAt: null, stoppedAt: null, majorTaskId: null, isMajorTask: 0, createdAt: now - 5000, updatedAt: now - 20 }],
  ])
  const messages: Table = new Map()
  for (let i = 1; i <= messageCount; i++) {
    messages.set(i, {
      rowid: i, id: i, projectId: 2, taskId: 3, kind: i % 2 === 0 ? 'agent' : 'user',
      text: `Message number ${i}`, title: null, status: null, runId: null, createdAt: now - 4000 + i,
      permissionRequestId: null, permissionStatus: null, capability: null, clearedAt: null,
    })
  }
  messages.set(messageCount + 1, {
    rowid: messageCount + 1, id: messageCount + 1, projectId: 3, taskId: 4, kind: 'agent',
    text: 'Beta hello', title: null, status: null, runId: null, createdAt: now - 100,
    permissionRequestId: null, permissionStatus: null, capability: null, clearedAt: null,
  })
  const runs: Table = new Map([
    [1, { rowid: 1, id: 1, projectId: 2, taskId: 3, workflow: 'default', currentStep: 'build', status: 'running', outcome: null, costUSD: 1.5, startedAt: now - 2000, endedAt: null, title: 'Run 1', workflowSnapshot: '', engineState: '{}', lastError: null, deliveryBranch: 'saturn/huge', baseBranch: 'main', mergedAt: null, pushedAt: null, linesChanged: 50, filesChanged: 3 }],
  ])
  return new Map<string, Table>([
    ['project', projects],
    ['task', chats],
    ['run', runs],
    ['agent', new Map()],
    ['chatMessage', messages],
    ['chatRequest', new Map()],
    ['runStep', new Map()],
    ['usage', new Map()],
    ['pin', new Map()],
    ['evidence', new Map()],
  ])
}

describe('runtime performance and bad-condition guarantees', () => {
  it('skips leadMessage in sqliteSnapshotReader and decodes columns via getColumnNames/get', async () => {
    const SQL = await initSqlJs({ wasmBinary: wasmBuf })
    const db = new SQL.Database()
    db.run(`
      CREATE TABLE project (id INTEGER PRIMARY KEY, name TEXT, score REAL, blob BLOB, empty TEXT);
      CREATE TABLE leadMessage (id INTEGER PRIMARY KEY, text TEXT);
      INSERT INTO project VALUES (7, 'saturn', 4.5, X'010203', NULL);
      INSERT INTO leadMessage VALUES (1, 'internal');
    `)
    const bytes = db.export()
    db.close()

    const tables = await sqliteSnapshotReader({ wasmBinary: wasmBuf })(bytes)
    expect(tables.has('leadMessage')).toBe(false)
    const row = tables.get('project')?.get(7)
    expect(row).toBeDefined()
    expect(row?.rowid).toBe(7)
    expect(row?.name).toBe('saturn')
    expect(row?.score).toBe(4.5)
    expect(row?.empty).toBeNull()
    expect(Array.from(row?.blob as Uint8Array)).toEqual([1, 2, 3])
  })

  it('incrementally updates only the dirty table and preserves unchanged per-task indexes', () => {
    const replica = new Replica(async () => new Map())
    replica.applySnapshot(makeBaseTables(5), 10)
    const before = readRecords(replica)
    const beforeChat3Msgs = recordIndexes(before).messagesByTask.get(3)

    // Upsert a message in chat 4
    replica.apply({
      seq: 11,
      changes: [{
        seq: 11, table: 'chatMessage', op: 'upsert', rowID: 99,
        row: { id: { i: 99 }, projectId: { i: 3 }, taskId: { i: 4 }, kind: { t: 'agent' }, text: { t: 'Delta' }, createdAt: { i: 1760000500 } },
      }],
    })
    const after = readRecords(replica)

    // Unchanged tables keep exact object identity
    expect(after.projects).toBe(before.projects)
    expect(after.chats).toBe(before.chats)
    expect(after.runs).toBe(before.runs)
    expect(after.usage).toBe(before.usage)
    // Chat 3's message index is strictly preserved while Chat 4 gets the new message
    expect(recordIndexes(after).messagesByTask.get(3)).toBe(beforeChat3Msgs)
    expect(recordIndexes(after).messagesByTask.get(4)?.map((m) => m.text)).toContain('Delta')

    // Clearing a message removes it from active messages
    replica.apply({
      seq: 12,
      changes: [{
        seq: 12, table: 'chatMessage', op: 'upsert', rowID: 99,
        row: { id: { i: 99 }, projectId: { i: 3 }, taskId: { i: 4 }, kind: { t: 'agent' }, text: { t: 'Delta' }, createdAt: { i: 1760000500 }, clearedAt: { i: 1760000600 } },
      }],
    })
    const afterClear = readRecords(replica)
    expect(recordIndexes(afterClear).messagesByTask.get(4)?.some((m) => m.id === 99)).toBe(false)

    // Ignoring leadMessage changes does not create table
    replica.apply({
      seq: 13,
      changes: [{ seq: 13, table: 'leadMessage', op: 'upsert', rowID: 1, row: { id: { i: 1 }, text: { t: 'ignored' } } }],
    })
    expect(replica.tables.has('leadMessage')).toBe(false)
  })

  it('keeps selectSummaries and selectSlices stable across live CPU/spend/alert heartbeats and bounds diffs', async () => {
    const replica = new Replica(async () => new Map())
    replica.applySnapshot(makeBaseTables(5), 10)
    const conn = { stop: () => {}, reconnectNow: () => {} } as any
    useApp.setState({
      daemonID: 'd1', daemonName: 'Studio', version: replica.version, live: emptyLive(),
      sessions: {
        d1: {
          connection: conn, replica,
          commands: { diffSummary: async (id: number) => ({ paths: [`f-${id}.ts`], added: 1, deleted: 0 }) } as any,
          daemonID: 'd1', primary: true, name: 'Studio', status: 'online', everOnline: true, offlineSince: null,
          live: emptyLive(), version: replica.version, activity: {}, diffs: {},
        },
      },
    })

    const initialSummaries = selectSummaries(useApp.getState())
    const initialSlices = selectSlices(useApp.getState())
    const initialAll = selectAllSummaries(useApp.getState())

    // Simulate CPU% + spend + planAlerts tick (agents and mergeQueue unchanged)
    const nextLive: LiveState = {
      ...useApp.getState().live,
      hostHealth: { level: 'green', cpuPercent: 42, load1: 2.1, load5: 1.9, cores: 12, memoryPercent: 55, memoryPressure: 'normal', diskPercent: 40, diskFreeBytes: 1e11, problems: [], sampledAt: '2026-01-01T00:00:00Z' },
      spend: { weekUSD: 12.5, monthUSD: 50 },
    }
    useApp.setState({ live: nextLive })

    expect(selectSummaries(useApp.getState())).toBe(initialSummaries)
    expect(selectSlices(useApp.getState())).toBe(initialSlices)
    expect(selectAllSummaries(useApp.getState())).toBe(initialAll)

    // Bound session.diffs to 30 entries across 45 loadDiff calls
    for (let i = 1; i <= 45; i++) useApp.getState().loadDiff(i)
    await waitFor(() => expect(Object.keys(useApp.getState().sessions.d1.diffs).length).toBeLessThanOrEqual(30))
    expect(useApp.getState().sessions.d1.diffs[45]?.status).toBe('ready')
    expect(useApp.getState().sessions.d1.diffs[1]).toBeUndefined()
  })

  it('coalesces 20 rapid WebSocket change frames into 1 store commit and performs 0 localStorage ops on CPU heartbeats', async () => {
    const tables = makeBaseTables(10)
    useApp.setState({ token: 'tok', chatID: 3 })
    render(<App socketURL={() => 'ws://fake'} readSnapshot={async () => new Map(Array.from(tables, ([k, v]) => [k, new Map(v)]))} socket={(url) => new FakeSocket(url) as unknown as WebSocket} delays={[50]} />)
    await waitFor(() => expect(FakeSocket.last).not.toBeNull())
    const sock = FakeSocket.last!

    await act(async () => {
      sock.push({ welcome: { _0: { daemon: { id: 'd1', name: 'Studio' }, protocolVersion: 1 } } })
      sock.push({ snapshotBegin: { _0: {} } })
      sock.push({ snapshotEnd: { _0: { seq: 100 } } })
      sock.push({
        live: {
          _0: {
            agents: [], mergeQueue: [], finishProgress: [],
            hostHealth: { level: 'green', cpuPercent: 20, load1: 1, load5: 1, cores: 8, memoryPercent: 40, memoryPressure: 'normal', diskPercent: 30, diskFreeBytes: 1e11, problems: [], sampledAt: '2026-01-01T00:00:00Z' },
            planAlerts: [{ id: 'alert-1', provider: 'claude', window: 'session', threshold: 25, utilization: 30, at: '2026-01-01T00:00:00Z' }],
          },
        },
      })
      await new Promise((r) => setTimeout(r, 20))
    })
    await screen.findByRole('main', { name: 'Chat' })

    // 20 rapid WS changes frames coalesce into 1 store notification
    let notifies = 0
    const unsub = useApp.subscribe(() => { notifies++ })
    await act(async () => {
      for (let i = 1; i <= 20; i++) {
        sock.push({
          changes: {
            _0: {
              seq: 100 + i,
              changes: [{
                seq: 100 + i, table: 'chatMessage', op: 'upsert', rowID: 5000 + i,
                row: { id: { i: 5000 + i }, projectId: { i: 3 }, taskId: { i: 4 }, kind: { t: 'agent' }, text: { t: `Burst ${i}` }, createdAt: { i: 1760001000 + i } },
              }],
            },
          },
        })
      }
      await new Promise((r) => setTimeout(r, 20))
    })
    unsub()
    expect(notifies).toBe(1)
    expect(useApp.getState().sessions.d1.replica.seq).toBe(120)
    expect(useApp.getState().sessions.d1.replica.row('chatMessage', 5020)?.text).toBe('Burst 20')

    // Subsequent CPU% live tick triggers ZERO localStorage reads/writes
    let lsOps = 0
    const origGet = Storage.prototype.getItem
    const origSet = Storage.prototype.setItem
    Storage.prototype.getItem = function (k: string) { lsOps++; return origGet.call(this, k) }
    Storage.prototype.setItem = function (k: string, v: string) { lsOps++; return origSet.call(this, k, v) }
    try {
      await act(async () => {
        sock.push({
          live: {
            _0: {
              agents: [], mergeQueue: [], finishProgress: [],
              hostHealth: { level: 'green', cpuPercent: 55, load1: 2, load5: 1.5, cores: 8, memoryPercent: 45, memoryPressure: 'normal', diskPercent: 30, diskFreeBytes: 1e11, problems: [], sampledAt: '2026-01-01T00:00:05Z' },
              planAlerts: [{ id: 'alert-1', provider: 'claude', window: 'session', threshold: 25, utilization: 30, at: '2026-01-01T00:00:00Z' }],
            },
          },
        })
        await new Promise((r) => setTimeout(r, 20))
      })
    } finally {
      Storage.prototype.getItem = origGet
      Storage.prototype.setItem = origSet
    }
    expect(lsOps).toBe(0)
  })

  it('windows huge chats to the latest 120 items and expands earlier messages on demand', async () => {
    const tables = makeBaseTables(250)
    useApp.setState({ token: 'tok', chatID: 3 })
    render(<App socketURL={() => 'ws://fake'} readSnapshot={async () => new Map(Array.from(tables, ([k, v]) => [k, new Map(v)]))} socket={(url) => new FakeSocket(url) as unknown as WebSocket} delays={[50]} />)
    await waitFor(() => expect(FakeSocket.last).not.toBeNull())
    const sock = FakeSocket.last!

    await act(async () => {
      sock.push({ welcome: { _0: { daemon: { id: 'd1', name: 'Studio' }, protocolVersion: 1 } } })
      sock.push({ snapshotBegin: { _0: {} } })
      sock.push({ snapshotEnd: { _0: { seq: 100 } } })
      sock.push({ live: { _0: { agents: [], mergeQueue: [], finishProgress: [], planAlerts: [] } } })
      await new Promise((r) => setTimeout(r, 20))
    })

    // Latest message is shown; oldest is hidden behind Show earlier button
    expect(await screen.findByText('Message number 250')).toBeInTheDocument()
    expect(screen.queryByText('Message number 1')).not.toBeInTheDocument()
    const earlierBtn = screen.getByRole('button', { name: 'Show earlier messages (130)' })
    fireEvent.click(earlierBtn)
    expect(screen.getByRole('button', { name: 'Show earlier messages (10)' })).toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Show earlier messages (10)' }))
    expect(screen.getByText('Message number 1')).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: /Show earlier messages/ })).not.toBeInTheDocument()

    // Selectors preserve thread reference when unrelated chat 4 changes
    const threadBefore = selectChatThread(useApp.getState(), 3)
    await act(async () => {
      sock.push({
        changes: {
          _0: {
            seq: 101,
            changes: [{
              seq: 101, table: 'chatMessage', op: 'upsert', rowID: 999,
              row: { id: { i: 999 }, projectId: { i: 3 }, taskId: { i: 4 }, kind: { t: 'agent' }, text: { t: 'Unrelated' }, createdAt: { i: 1760002000 } },
            }],
          },
        },
      })
      await new Promise((r) => setTimeout(r, 20))
    })
    expect(selectChatThread(useApp.getState(), 3)).toBe(threadBefore)
  })

  it('windows ReviewChanges for large diffs and keeps selected reviewFile visible', async () => {
    const replica = new Replica(async () => new Map())
    replica.applySnapshot(makeBaseTables(5), 1)
    const paths = Array.from({ length: 260 }, (_, i) => `src/file-${i}.ts`)
    const files = paths.map((path, i) => ({ path, added: i + 1, deleted: i % 5 }))
    useApp.setState({
      daemonID: 'd1', daemonName: 'Studio', version: replica.version, live: emptyLive(), chatID: 3, reviewing: true, reviewFile: null,
      sessions: {
        d1: {
          connection: { stop: () => {}, reconnectNow: () => {} } as any, replica,
          commands: { diffSummary: async () => ({ paths, files, added: 500, deleted: 100 }) } as any,
          daemonID: 'd1', primary: true, name: 'Studio', status: 'online', everOnline: true, offlineSince: null,
          live: emptyLive(), version: replica.version, activity: {},
          diffs: { 1: { status: 'ready', diff: { paths, files, added: 500, deleted: 100 } } },
        },
      },
    })

    const { rerender } = render(<ReviewChanges />)
    expect(await screen.findByText('src/file-0.ts')).toBeInTheDocument()
    expect(screen.queryByText('src/file-250.ts')).not.toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Show more files (160 remaining)' }))
    expect(screen.getByText('src/file-150.ts')).toBeInTheDocument()

    // Selecting a deep reviewFile expands to include it immediately
    act(() => useApp.setState({ reviewFile: 'src/file-250.ts' }))
    rerender(<ReviewChanges />)
    expect(screen.getByText('src/file-250.ts')).toBeInTheDocument()
  })

  it('computes childTaskCards, commanderBadge, nestUnderMajorTasks, and projectSections accurately via indexes', () => {
    const tables = makeBaseTables(10)
    // Add an open question on child task 3 (parentChatId = 2) and unread report on chat 2
    tables.get('chatRequest')!.set(10, {
      rowid: 10, id: 10, projectId: 2, taskId: 3, runId: 1, agentId: null, kind: 'question',
      title: 'Which port?', body: 'Pick a port', status: 'open', response: null, questions: '[]', createdAt: 1760000100, resolvedAt: null,
    })
    tables.get('chatMessage')!.set(50, {
      rowid: 50, id: 50, projectId: 2, taskId: 2, kind: 'agent', text: 'Task ready', title: 'task-report:3:ready-to-merge',
      status: null, runId: null, createdAt: 1760000200, permissionRequestId: null, permissionStatus: null, capability: null, clearedAt: null,
    })
    const replica = new Replica(async () => new Map())
    replica.applySnapshot(tables, 1)
    const records = readRecords(replica)

    const thread = chatThread(records, 2, [])
    expect(thread.some((item) => item.type === 'taskCard' && item.task.id === 3)).toBe(true)

    const commander = records.chats.find((chat) => chat.id === 2)!
    expect(commanderBadge(records, commander)).toBe('readyToMerge')

    const sums = chatSummaries(records, emptyLive())
    const sections = projectSections(visibleProjects(records), nestUnderMajorTasks(sums.open), false)
    expect(sections.projects.map((entry) => entry.project.name)).toContain('alpha')
  })
})
