import type { ChangeBatch, DBValue, RowChange } from './protocol'
import { fromBase64 } from './protocol'

export type Value = null | number | string | Uint8Array
export type Row = Record<string, Value> & { rowid: number }
export type Table = Map<number, Row>
export type Tables = Map<string, Table>

export type SnapshotReader = (bytes: Uint8Array) => Promise<Tables>

export const UNREPLICATED_TABLES = new Set(['changeLog', 'grdb_migrations', 'sqlite_sequence', 'leadMessage'])

const MAX_DELTA_LOG = 1024

export interface TableDelta {
  table: string
  rowID: number
}

interface LoggedDelta extends TableDelta {
  version: number
}

function decodeValue(value: DBValue | undefined): Value {
  if (value === null || value === undefined) return null
  if ('i' in value) return value.i
  if ('r' in value) return value.r
  if ('t' in value) return value.t
  if ('b' in value) return fromBase64(value.b)
  return null
}

function decodeRow(rowID: number, row: Record<string, DBValue>): Row {
  const decoded: Row = { rowid: rowID }
  for (const [column, value] of Object.entries(row)) decoded[column] = decodeValue(value)
  return decoded
}

export class Replica {
  tables: Tables = new Map()
  seq: number | null = null
  version = 0
  snapshotVersion = 0
  private lastTrackedVersion = 0
  private deltaBaseVersion = 0
  private deltaLog: LoggedDelta[] = []
  private chunks: Uint8Array[] = []
  private receiving = false

  constructor(private readSnapshot: SnapshotReader) {}

  get isReady(): boolean {
    return this.seq !== null && !this.receiving
  }

  table(name: string): Table {
    return this.tables.get(name) ?? new Map()
  }

  rows(name: string): Row[] {
    return Array.from(this.table(name).values())
  }

  row(name: string, rowID: number | null | undefined): Row | undefined {
    if (rowID === null || rowID === undefined) return undefined
    return this.tables.get(name)?.get(rowID)
  }

  deltasSince(fromVersion: number, fromSnapshotVersion: number): TableDelta[] | null {
    if (fromSnapshotVersion !== this.snapshotVersion) return null
    if (this.version !== this.lastTrackedVersion) return null
    if (fromVersion < this.deltaBaseVersion || fromVersion > this.version) return null
    if (fromVersion === this.version) return []
    const result: TableDelta[] = []
    for (const entry of this.deltaLog) {
      if (entry.version > fromVersion) result.push({ table: entry.table, rowID: entry.rowID })
    }
    return result
  }

  beginSnapshot(): void {
    this.chunks = []
    this.receiving = true
  }

  addChunk(data: string): void {
    this.chunks.push(fromBase64(data))
  }

  async endSnapshot(seq: number): Promise<void> {
    const size = this.chunks.reduce((total, chunk) => total + chunk.length, 0)
    const bytes = new Uint8Array(size)
    let offset = 0
    for (const chunk of this.chunks) {
      bytes.set(chunk, offset)
      offset += chunk.length
    }
    this.chunks = []
    this.applySnapshot(await this.readSnapshot(bytes), seq)
  }

  applySnapshot(tables: Tables, seq: number): void {
    for (const name of UNREPLICATED_TABLES) tables.delete(name)
    this.tables = tables
    this.seq = seq
    this.receiving = false
    this.snapshotVersion++
    this.version++
    this.lastTrackedVersion = this.version
    this.deltaLog = []
    this.deltaBaseVersion = this.version
  }

  resync(): void {
    this.seq = null
  }

  apply(batch: ChangeBatch): void {
    const tracked = this.version === this.lastTrackedVersion
    const nextVersion = this.version + 1
    if (!tracked) {
      this.deltaLog = []
      this.deltaBaseVersion = nextVersion
    }
    for (const change of batch.changes) {
      if (this.applyChange(change)) {
        this.deltaLog.push({ version: nextVersion, table: change.table, rowID: change.rowID })
      }
    }
    this.seq = batch.seq
    this.version = nextVersion
    this.lastTrackedVersion = nextVersion
    if (this.deltaLog.length > MAX_DELTA_LOG) {
      const drop = this.deltaLog.length - MAX_DELTA_LOG
      const droppedVersion = this.deltaLog[drop - 1].version
      let cut = drop
      while (cut < this.deltaLog.length && this.deltaLog[cut].version === droppedVersion) cut++
      this.deltaLog = this.deltaLog.slice(cut)
      this.deltaBaseVersion = droppedVersion
    }
  }

  private applyChange(change: RowChange): boolean {
    if (UNREPLICATED_TABLES.has(change.table)) return false
    let table = this.tables.get(change.table)
    if (change.op === 'delete') {
      table?.delete(change.rowID)
      return true
    }
    if (!change.row) return false
    if (!table) {
      table = new Map()
      this.tables.set(change.table, table)
    }
    table.set(change.rowID, decodeRow(change.rowID, change.row))
    return true
  }
}
