import type { CommandFailure, DaemonEvent, FileKind, LiveState, ResultEnvelope, Welcome } from './protocol'
import { UNAUTHORIZED_CLOSE, UNKNOWN_MACHINE_CLOSE, UNREACHABLE_CLOSE, decodeJSONData, decodeLive, decodeMessage, encodeJSONData, encodeMessage, fromBase64, newUUID, PROTOCOL_VERSION } from './protocol'

type FileChunkPayload = Extract<ReturnType<typeof decodeMessage>, { kind: 'fileChunk' }>['value']
import type { Replica } from './replica'
import { readStored, writeStored } from './storage'

export type ConnectionStatus = 'connecting' | 'syncing' | 'online' | 'offline' | 'unauthorized' | 'refused'

{ UNAUTHORIZED_CLOSE }
const CLIENT_ID_KEY = 'saturn.clientID'
const RECONNECT_DELAYS = [500, 1000, 2000, 4000, 8000, 15000]

export class CommandError extends Error {
  code: CommandFailure['code'] | 'offline'

  constructor(failure: { code: CommandFailure['code'] | 'offline'; message: string }) {
    super(failure.message)
    this.code = failure.code
  }
}

export interface ConnectionBatch {
  replicaChanged: boolean
  live?: LiveState
  online?: boolean
}

interface ConnectionEvents {
  onStatus?: (status: ConnectionStatus, detail?: string) => void
  onReplica?: () => void
  onLive?: (live: LiveState) => void
  onBatch?: (batch: ConnectionBatch) => void
  onWelcome?: (welcome: Welcome) => void
  onEvent?: (event: DaemonEvent) => void
}

export interface ConnectionOptions extends ConnectionEvents {
  url: string
  token: string
  replica: Replica
  socket?: (url: string) => WebSocket
  delays?: number[]
}

interface PendingFile {
  parts: Uint8Array[]
  resolve: (data: Uint8Array) => void
  reject: (error: Error) => void
}

export function socketURL(location: { protocol: string; host: string; pathname?: string }, token: string, daemonID?: string): string {
  const scheme = location.protocol === 'https:' ? 'wss:' : 'ws:'
  const path = daemonID ? `/ws/fleet/${encodeURIComponent(daemonID)}` : '/ws'
  return `${scheme}//${location.host}${path}?token=${encodeURIComponent(token)}`
}

function closeDetail(code: number, reason?: string): string | undefined {
  if (code === UNREACHABLE_CLOSE) return reason || 'The machine is unreachable.'
  if (code === UNKNOWN_MACHINE_CLOSE) return reason || 'Unknown machine.'
  return undefined
}

function clientID(): string {
  const stored = readStored(CLIENT_ID_KEY)
  if (stored) return stored
  const id = newUUID()
  writeStored(CLIENT_ID_KEY, id)
  return id
}

interface IncomingFrame {
  socket: WebSocket
  text: string
}

export class Connection {
  status: ConnectionStatus = 'connecting'
  daemonID: string | undefined
  private socket: WebSocket | null = null
  private attempt = 0
  private timer: ReturnType<typeof setTimeout> | null = null
  private stopped = false
  private incoming: IncomingFrame[] = []
  private draining = false
  private pending = new Map<string, { resolve: (value: unknown) => void; reject: (error: Error) => void }>()
  private files = new Map<string, PendingFile>()

  constructor(private options: ConnectionOptions) {}

  start(): void {
    this.stopped = false
    this.open()
  }

  stop(): void {
    this.stopped = true
    this.incoming = []
    if (this.timer) clearTimeout(this.timer)
    this.timer = null
    const socket = this.socket
    this.socket = null
    if (socket && socket.readyState <= 1) {
      try {
        socket.send(encodeMessage('bye', undefined))
      } catch {
        // closing anyway
      }
      socket.close()
    }
    this.failPending('The connection closed.')
  }

  reconnectNow(): void {
    if (this.stopped || this.socket) return
    if (this.timer) clearTimeout(this.timer)
    this.timer = null
    this.open()
  }

  send<T>(name: string, args: unknown): Promise<T> {
    const socket = this.socket
    if (!socket || socket.readyState !== 1 || this.status === 'connecting') {
      return Promise.reject(new CommandError({ code: 'offline', message: 'Saturn is offline. Try again when it reconnects.' }))
    }
    const id = newUUID()
    return new Promise<T>((resolve, reject) => {
      this.pending.set(id, { resolve: resolve as (value: unknown) => void, reject })
      socket.send(encodeMessage('command', { id, name, args: encodeJSONData(args) }))
    })
  }

  readFile(kind: FileKind, id: string): Promise<Uint8Array> {
    const socket = this.socket
    if (!socket || socket.readyState !== 1) return Promise.reject(new Error('Saturn is offline.'))
    const requestID = newUUID()
    return new Promise((resolve, reject) => {
      this.files.set(requestID, { parts: [], resolve, reject })
      socket.send(encodeMessage('file', { requestID, kind, id, offset: 0, follow: false }))
    })
  }

  private setStatus(status: ConnectionStatus, detail?: string): void {
    this.status = status
    this.options.onStatus?.(status, detail)
  }

  private open(): void {
    if (this.options.replica.seq === null && this.status !== 'offline') this.setStatus('connecting')
    const factory = this.options.socket ?? ((url: string) => new WebSocket(url))
    let socket: WebSocket
    try {
      socket = factory(this.options.url)
    } catch {
      this.scheduleReconnect()
      return
    }
    this.socket = socket
    socket.onopen = () => this.sendHello(socket)
    socket.onmessage = (event) => {
      const text = typeof event.data === 'string' ? event.data : new TextDecoder().decode(event.data as ArrayBuffer)
      this.incoming.push({ socket, text })
      this.scheduleDrain()
    }
    socket.onclose = (event) => this.closed(socket, event.code, event.reason)
    socket.onerror = () => undefined
  }

  private scheduleDrain(): void {
    if (this.draining || this.stopped || this.incoming.length === 0) return
    this.draining = true
    queueMicrotask(() => void this.drain())
  }

  private sendHello(socket: WebSocket): void {
    const seq = this.options.replica.seq
    socket.send(encodeMessage('hello', {
      clientID: clientID(),
      protocolVersion: PROTOCOL_VERSION,
      ...(this.daemonID ? { daemonID: this.daemonID } : {}),
      ...(seq !== null ? { lastSeq: seq } : {}),
    }))
  }

  private closed(socket: WebSocket, code: number, reason?: string): void {
    if (this.socket !== socket) return
    this.socket = null
    this.incoming = []
    this.failPending('The connection dropped before Saturn answered.')
    if (this.stopped) return
    if (code === UNAUTHORIZED_CLOSE) {
      this.stopped = true
      this.setStatus('unauthorized')
      return
    }
    if (this.status === 'refused') return
    this.setStatus('offline', closeDetail(code, reason))
    this.scheduleReconnect()
  }

  private scheduleReconnect(): void {
    if (this.stopped) return
    const delays = this.options.delays ?? RECONNECT_DELAYS
    const delay = delays[Math.min(this.attempt, delays.length - 1)]
    this.attempt++
    this.timer = setTimeout(() => {
      this.timer = null
      this.open()
    }, delay)
  }

  private failPending(message: string): void {
    for (const { reject } of this.pending.values()) reject(new CommandError({ code: 'offline', message }))
    this.pending.clear()
    for (const file of this.files.values()) file.reject(new Error(message))
    this.files.clear()
  }

  private async drain(): Promise<void> {
    let replicaChanged = false
    let pendingLive: LiveState | undefined
    let onlineSocket: WebSocket | null = null

    const flush = () => {
      const online = onlineSocket !== null && onlineSocket === this.socket
      onlineSocket = null
      if (!replicaChanged && !pendingLive && !online) return
      const batch: ConnectionBatch = { replicaChanged, live: pendingLive, online }
      replicaChanged = false
      pendingLive = undefined
      if (batch.online) this.status = 'online'
      if (this.options.onBatch) {
        this.options.onBatch(batch)
      } else {
        if (batch.replicaChanged) this.options.onReplica?.()
        if (batch.live) this.options.onLive?.(batch.live)
        if (batch.online) this.options.onStatus?.('online')
      }
    }

    let source: WebSocket | null = null
    try {
      while (!this.stopped) {
        const frame = this.incoming.shift()
        if (!frame) break
        if (frame.socket !== this.socket) continue
        source = frame.socket
        const text = frame.text
        const message = decodeMessage(text)
        const replica = this.options.replica
        switch (message.kind) {
          case 'welcome':
            flush()
            this.daemonID = message.value.daemon.id
            this.attempt = 0
            this.options.onWelcome?.(message.value)
            this.setStatus('syncing')
            break
          case 'refused':
            flush()
            this.setStatus('refused', message.value.message)
            this.stopped = true
            this.socket?.close()
            break
          case 'resync':
            replica.resync()
            break
          case 'snapshotBegin':
            replica.beginSnapshot()
            break
          case 'snapshotChunk':
            replica.addChunk(message.value.data)
            break
          case 'snapshotEnd':
            await replica.endSnapshot(message.value.seq)
            replicaChanged = true
            break
          case 'changes':
            replica.apply(message.value)
            replicaChanged = true
            break
          case 'live':
            pendingLive = decodeLive(message.value)
            if (this.status !== 'online') onlineSocket = source
            break
          case 'result':
            flush()
            this.resolve(message.value)
            break
          case 'fileChunk':
            this.receiveFileChunk(message.value)
            break
          case 'event':
            flush()
            this.options.onEvent?.(message.value)
            break
          default:
            break
        }
      }
      if (!this.stopped) flush()
    } catch {
      this.incoming = this.incoming.filter((frame) => frame.socket !== source)
      source?.close()
      if (!this.stopped) flush()
    } finally {
      this.draining = false
      this.scheduleDrain()
    }
  }

  private receiveFileChunk(chunk: FileChunkPayload): void {
    const file = this.files.get(chunk.requestID)
    if (!file) return
    if (chunk.error) {
      this.files.delete(chunk.requestID)
      file.reject(new Error(chunk.error))
      return
    }
    if (chunk.data) file.parts.push(fromBase64(chunk.data))
    if (chunk.end) {
      this.files.delete(chunk.requestID)
      const size = file.parts.reduce((total, part) => total + part.length, 0)
      const data = new Uint8Array(size)
      let offset = 0
      for (const part of file.parts) {
        data.set(part, offset)
        offset += part.length
      }
      file.resolve(data)
    }
  }

  private resolve(result: ResultEnvelope): void {
    const pending = this.pending.get(result.id)
    if (!pending) return
    this.pending.delete(result.id)
    if (result.error) {
      pending.reject(new CommandError(result.error))
      return
    }
    pending.resolve(result.ok ? decodeJSONData(result.ok) : undefined)
  }
}
