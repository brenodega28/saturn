import { describe, expect, it } from 'vitest'
import type { DBValue, RowChange } from '../src/protocol'
import type { RecordIndexes, Records } from '../src/records'
import { readRecords, recordIndexes } from '../src/records'
import type { Row, Tables } from '../src/replica'
import { Replica } from '../src/replica'

type Columns = Record<string, number | string | null>
type ListName = keyof Records
type IndexName = keyof RecordIndexes

const AT = '2026-12-01 10:00:00.000'
const LATER = '2026-12-01 11:00:00.000'
const NULL_COLUMNS = { createdAt: null, startedAt: null, updatedAt: null, taskId: null, runId: null, kind: null, status: null, title: null }

interface TableCase {
  list: ListName
  table: string
  first: Columns
  second: Columns
  changed: Columns
  read: (record: never) => unknown
  indexes: IndexName[]
}

const TABLES: TableCase[] = [
  { list: 'pins', table: 'pin', first: { runId: 1, title: 'a' }, second: { runId: 2, title: 'b' }, changed: { runId: 1, title: 'c' }, read: (pin: Records['pins'][number]) => pin.title, indexes: [] },
  { list: 'evidence', table: 'evidence', first: { runId: 1, title: 'a' }, second: { runId: 2, title: 'b' }, changed: { runId: 1, title: 'c' }, read: (item: Records['evidence'][number]) => item.title, indexes: [] },
  { list: 'projects', table: 'project', first: { name: 'a' }, second: { name: 'b' }, changed: { name: 'c' }, read: (project: Records['projects'][number]) => project.name, indexes: [] },
  {
    list: 'chats', table: 'task', first: { title: 'a', kind: 'task', parentChatId: 9 }, second: { title: 'b' }, changed: { title: 'c', kind: 'task', parentChatId: 9 },
    read: (chat: Records['chats'][number]) => chat.title, indexes: ['chatById', 'childTasksByParent'],
  },
  { list: 'runs', table: 'run', first: { title: 'a', taskId: 1 }, second: { title: 'b', taskId: 1 }, changed: { title: 'c', taskId: 2 }, read: (run: Records['runs'][number]) => run.title, indexes: ['runById', 'runsByTask'] },
  {
    list: 'agents', table: 'agent', first: { name: 'a', taskId: 1, runId: 1 }, second: { name: 'b', taskId: 1, runId: 1 }, changed: { name: 'c', taskId: 2, runId: 2 },
    read: (agent: Records['agents'][number]) => agent.name, indexes: ['agentById', 'agentsByRun', 'ownerByTask'],
  },
  {
    list: 'messages', table: 'chatMessage', first: { text: 'a', kind: 'agent', taskId: 1, createdAt: AT }, second: { text: 'b', kind: 'user', taskId: 1, createdAt: AT },
    changed: { text: 'c', kind: 'agent', taskId: 2, createdAt: LATER }, read: (message: Records['messages'][number]) => message.text, indexes: ['messagesByTask', 'messageStatsByTask'],
  },
  { list: 'requests', table: 'chatRequest', first: { title: 'a', taskId: 1 }, second: { title: 'b', taskId: 1 }, changed: { title: 'c', taskId: 2 }, read: (request: Records['requests'][number]) => request.title, indexes: ['requestsByTask'] },
  { list: 'steps', table: 'runStep', first: { stepId: 'a', runId: 1 }, second: { stepId: 'b', runId: 1 }, changed: { stepId: 'c', runId: 2 }, read: (step: Records['steps'][number]) => step.stepId, indexes: ['stepsByRun'] },
  { list: 'usage', table: 'usage', first: { costUSD: 1 }, second: { costUSD: 2 }, changed: { costUSD: 3 }, read: (usage: Records['usage'][number]) => usage.costUSD, indexes: [] },
]

const FIRST_ID = 7
const SECOND_ID = 3
const NEW_ID = 5

function tablesWith(rows: (entry: TableCase) => [number, Columns][]): Tables {
  return new Map(TABLES.map((entry) => [entry.table, new Map(rows(entry).map(([rowid, columns]) => [rowid, { rowid, ...columns } as Row]))]))
}

function loadedReplica(rows: (entry: TableCase) => [number, Columns][] = (entry) => [[FIRST_ID, entry.first], [SECOND_ID, entry.second]]): Replica {
  const replica = new Replica(async () => new Map())
  replica.applySnapshot(tablesWith(rows), 1)
  return replica
}

function upsert(table: string, rowID: number, columns: Columns): RowChange {
  const encoded = Object.entries(columns).map(([name, value]): [string, DBValue] => [name, value === null ? null : typeof value === 'number' ? { r: value } : { t: value }])
  return { seq: 2, table, op: 'upsert', rowID, row: Object.fromEntries(encoded) }
}

function remove(table: string, rowID: number): RowChange {
  return { seq: 2, table, op: 'delete', rowID }
}

function applyAndRead(replica: Replica, ...changes: RowChange[]): Records {
  replica.apply({ seq: (replica.seq ?? 0) + 1, changes })
  return readRecords(replica)
}

function valuesOf(records: Records, entry: TableCase): unknown[] {
  return (records[entry.list] as never[]).map(entry.read)
}

function rebuiltFrom(replica: Replica): Records {
  const fresh = new Replica(async () => new Map())
  fresh.applySnapshot(new Map(replica.tables), 1)
  return readRecords(fresh)
}

function expectOnlyTheseReplaced(before: Records, after: Records, entry: TableCase): void {
  const [indexesBefore, indexesAfter] = [recordIndexes(before), recordIndexes(after)]
  for (const other of TABLES) {
    if (other === entry) expect(after[other.list], other.list).not.toBe(before[other.list])
    else expect(after[other.list], other.list).toBe(before[other.list])
    for (const index of other.indexes) {
      if (other === entry) expect(indexesAfter[index], index).not.toBe(indexesBefore[index])
      else expect(indexesAfter[index], index).toBe(indexesBefore[index])
    }
  }
}

describe('reading a whole snapshot', () => {
  it.each(TABLES)('lists $list in the order of the table, not by id', (entry) => {
    expect(valuesOf(readRecords(loadedReplica()), entry)).toEqual([entry.first, entry.second].map((columns) => columns.title ?? columns.name ?? columns.text ?? columns.stepId ?? columns.costUSD))
  })

  it('reads every list as empty when no table arrived', () => {
    const replica = new Replica(async () => new Map())
    replica.applySnapshot(new Map(), 1)
    const records = readRecords(replica)
    expect(records).toEqual({ pins: [], evidence: [], projects: [], chats: [], runs: [], agents: [], messages: [], requests: [], steps: [], usage: [] })
    for (const [name, index] of Object.entries(recordIndexes(records))) expect(index.size, name).toBe(0)
  })

  it('fills in the same defaults for null columns as for missing ones, and ignores unknown columns', () => {
    const missing = readRecords(loadedReplica(() => [[1, {}]]))
    expect(readRecords(loadedReplica(() => [[1, { ...NULL_COLUMNS, somethingNew: 'x' }]]))).toEqual(missing)
    expect(missing.steps[0].iteration).toBe(1)
    expect(missing.chats[0].createdAt).toEqual(new Date(0))
  })

  it('leaves cleared messages out', () => {
    const replica = loadedReplica((entry) => [[1, entry.first], [2, { ...entry.second, clearedAt: LATER }]])
    expect(readRecords(replica).messages.map((message) => message.id)).toEqual([1])
  })

  it('groups the records in its indexes', () => {
    const indexes = recordIndexes(readRecords(loadedReplica()))
    const idsOf = (groups: Map<number, { id: number }[]>) => Array.from(groups, ([key, items]) => [key, items.map((item) => item.id)])
    expect([...indexes.chatById.keys()]).toEqual([FIRST_ID, SECOND_ID])
    expect([...indexes.runById.keys()]).toEqual([FIRST_ID, SECOND_ID])
    expect([...indexes.agentById.keys()]).toEqual([FIRST_ID, SECOND_ID])
    expect(idsOf(indexes.childTasksByParent)).toEqual([[9, [FIRST_ID]]])
    expect(idsOf(indexes.runsByTask)).toEqual([[1, [FIRST_ID, SECOND_ID]]])
    expect(idsOf(indexes.agentsByRun)).toEqual([[1, [FIRST_ID, SECOND_ID]]])
    expect(idsOf(indexes.messagesByTask)).toEqual([[1, [FIRST_ID, SECOND_ID]]])
    expect(idsOf(indexes.requestsByTask)).toEqual([[1, [FIRST_ID, SECOND_ID]]])
    expect(idsOf(indexes.stepsByRun)).toEqual([[1, [FIRST_ID, SECOND_ID]]])
    expect(indexes.ownerByTask.get(1)?.id).toBe(SECOND_ID)
    expect(indexes.messageStatsByTask.get(1)).toMatchObject({ count: 2, openProposals: 0, pendingPermissions: 0 })
  })
})

describe('reading a change to one table', () => {
  it.each(TABLES)('replaces an updated row of $list in place and leaves the rest alone', (entry) => {
    const replica = loadedReplica()
    const before = readRecords(replica)
    const kept = before[entry.list][1]
    const listBefore = [...before[entry.list]]
    const after = applyAndRead(replica, upsert(entry.table, FIRST_ID, entry.changed))
    expect(valuesOf(after, entry)).toEqual(valuesOf(rebuiltFrom(replica), entry))
    expect(after[entry.list][1]).toBe(kept)
    expect(before[entry.list]).toEqual(listBefore)
    expectOnlyTheseReplaced(before, after, entry)
    expect(recordIndexes(after)).toEqual(recordIndexes(rebuiltFrom(replica)))
  })

  it.each(TABLES)('appends a new row of $list', (entry) => {
    const replica = loadedReplica()
    const before = readRecords(replica)
    const after = applyAndRead(replica, upsert(entry.table, NEW_ID, entry.changed))
    expect(after[entry.list]).toHaveLength(3)
    expect(after[entry.list].slice(0, 2)).toEqual(before[entry.list])
    expect(after).toEqual(rebuiltFrom(replica))
    expectOnlyTheseReplaced(before, after, entry)
    expect(recordIndexes(after)).toEqual(recordIndexes(rebuiltFrom(replica)))
  })

  it.each(TABLES)('drops a deleted row of $list and puts it last when it returns', (entry) => {
    const replica = loadedReplica()
    const before = readRecords(replica)
    const without = applyAndRead(replica, remove(entry.table, FIRST_ID))
    expect(valuesOf(without, entry)).toEqual([entry.read(before[entry.list][1] as never)])
    expectOnlyTheseReplaced(before, without, entry)
    expect(recordIndexes(without)).toEqual(recordIndexes(rebuiltFrom(replica)))
    const back = applyAndRead(replica, upsert(entry.table, FIRST_ID, entry.first))
    expect(valuesOf(back, entry)).toEqual([entry.read(before[entry.list][1] as never), entry.read(before[entry.list][0] as never)])
    expect(back).toEqual(rebuiltFrom(replica))
  })

  it.each(TABLES)('reads a first row of $list into a table the snapshot did not have', (entry) => {
    const replica = new Replica(async () => new Map())
    replica.applySnapshot(new Map(), 1)
    readRecords(replica)
    expect(applyAndRead(replica, upsert(entry.table, 1, entry.first))).toEqual(rebuiltFrom(replica))
  })

  it.each(TABLES)('keeps the $list array when an unknown row is deleted', (entry) => {
    const replica = loadedReplica()
    const before = readRecords(replica)
    const after = applyAndRead(replica, remove(entry.table, 99))
    expect(after).not.toBe(before)
    for (const { list } of TABLES) expect(after[list], list).toBe(before[list])
    expect(recordIndexes(after)).toEqual(recordIndexes(before))
  })
})

describe('reading other changes', () => {
  it('returns the same records when nothing was applied or a batch was empty', () => {
    const replica = loadedReplica()
    const records = readRecords(replica)
    expect(readRecords(replica)).toBe(records)
    expect(applyAndRead(replica)).toBe(records)
  })

  it('keeps every list and index when only an unknown table changed', () => {
    const replica = loadedReplica()
    const before = readRecords(replica)
    const after = applyAndRead(replica, upsert('somethingNew', 1, { a: 1 }))
    for (const { list } of TABLES) expect(after[list], list).toBe(before[list])
    expect(recordIndexes(after)).toBe(recordIndexes(before))
  })

  it('applies a batch that touches every table at once', () => {
    const replica = loadedReplica()
    readRecords(replica)
    const after = applyAndRead(replica, ...TABLES.flatMap((entry) => [upsert(entry.table, NEW_ID, entry.changed), remove(entry.table, SECOND_ID)]))
    expect(after).toEqual(rebuiltFrom(replica))
    expect(recordIndexes(after)).toEqual(recordIndexes(rebuiltFrom(replica)))
  })

  it('builds everything again after a new snapshot', () => {
    const replica = loadedReplica()
    const before = readRecords(replica)
    replica.applySnapshot(new Map(replica.tables), 2)
    const after = readRecords(replica)
    expect(after).toEqual(before)
    for (const { list } of TABLES) expect(after[list], list).not.toBe(before[list])
  })
})

describe('reading message changes', () => {
  const message = (text: string, more: Columns = {}): Columns => ({ text, kind: 'agent', taskId: 1, createdAt: AT, ...more })
  const loaded = () => loadedReplica((entry) => (entry.list === 'messages' ? [[1, message('a')], [2, message('b')], [3, message('c', { taskId: 2 })]] : []))
  const texts = (records: Records, chatID: number) => recordIndexes(records).messagesByTask.get(chatID)?.map((item) => item.text)

  it('moves an updated message to the end of its chat, though a full read keeps its place', () => {
    const replica = loaded()
    readRecords(replica)
    const after = applyAndRead(replica, upsert('chatMessage', 1, message('a2')))
    expect(after.messages.map((item) => item.text)).toEqual(['a2', 'b', 'c'])
    expect(texts(after, 1)).toEqual(['b', 'a2'])
    expect(texts(rebuiltFrom(replica), 1)).toEqual(['a2', 'b'])
  })

  it('keeps the messages of the chats a change did not touch', () => {
    const replica = loaded()
    const before = recordIndexes(readRecords(replica))
    const after = recordIndexes(applyAndRead(replica, upsert('chatMessage', 4, message('d'))))
    expect(after.messagesByTask.get(2)).toBe(before.messagesByTask.get(2))
    expect(after.messageStatsByTask.get(2)).toBe(before.messageStatsByTask.get(2))
    expect(after.messageStatsByTask.get(1)?.count).toBe(3)
  })

  it('drops a message when it is cleared and forgets a chat with none left', () => {
    const replica = loaded()
    readRecords(replica)
    const after = applyAndRead(replica, upsert('chatMessage', 3, message('c', { taskId: 2, clearedAt: LATER })))
    expect(after.messages.map((item) => item.text)).toEqual(['a', 'b'])
    expect(recordIndexes(after).messagesByTask.has(2)).toBe(false)
    expect(recordIndexes(after).messageStatsByTask.has(2)).toBe(false)
  })

  it('leaves out a message that arrives cleared and keeps the message indexes', () => {
    const replica = loaded()
    const before = readRecords(replica)
    const after = applyAndRead(replica, upsert('chatMessage', 4, message('d', { clearedAt: LATER })))
    expect(after.messages).toBe(before.messages)
    expect(recordIndexes(after).messagesByTask).toBe(recordIndexes(before).messagesByTask)
    expect(recordIndexes(after).messageStatsByTask).toBe(recordIndexes(before).messageStatsByTask)
  })

  it('moves a message between chats and counts what needs an answer', () => {
    const replica = loaded()
    readRecords(replica)
    const after = applyAndRead(
      replica,
      upsert('chatMessage', 1, message('a', { taskId: 2, kind: 'proposal', status: 'open', createdAt: LATER })),
      upsert('chatMessage', 4, message('d', { kind: 'permission', permissionStatus: 'pending' })),
    )
    expect(texts(after, 1)).toEqual(['b', 'd'])
    expect(texts(after, 2)).toEqual(['c', 'a'])
    expect(recordIndexes(after).messageStatsByTask).toEqual(recordIndexes(rebuiltFrom(replica)).messageStatsByTask)
  })
})
