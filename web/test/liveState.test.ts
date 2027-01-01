import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { LiveState } from '../src/protocol'
import { decodeLive, emptyLive } from '../src/protocol'
import { useApp } from '../src/store'

const EMPTY: LiveState = {
  agents: new Map(), drivingRunIDs: new Set(), waitingForCapacity: new Set(), usageRevision: 0, hostName: '', agyModels: [],
  autoFailover: true, providerLimits: {}, claudeModelVersions: {}, mergeQueue: [], hostHealth: null, finishProgress: [],
  spend: null, planLimits: null, planAlerts: [], planLimitGuards: [],
}

const AGENT = { isRunning: true, isQueued: false, isStopping: false, queuedMessages: [], queuedMessageIds: [4, 5] }

const FULL = {
  agents: { 74: AGENT },
  drivingRunIDs: [1, 2],
  waitingForCapacity: [3, 4],
  usageRevision: 7,
  environment: { hostName: 'Studio', homeDirectory: '/', providerReady: true, agyModels: [{ id: 'gemini', name: 'Gemini' }], autoFailover: false },
  providerLimits: { claude: '2026-01-01T00:00:00Z' },
  claudeModelVersions: { opus: 'claude-opus-5-6' },
  mergeQueue: [{ taskId: 7, position: 1 }],
  hostHealth: { level: 'green', cpuPercent: 20 },
  finishProgress: [{ runId: 1, stage: 'merging' }],
  spend: { weekUSD: 10, monthUSD: 40 },
  planLimits: { claude: { session: 12 } },
  planAlerts: [{ id: 'alert-1', threshold: 25 }],
  planLimitGuards: [{ provider: 'claude', isHolding: true }],
}

const CHANGES: Record<keyof LiveState, object> = {
  agents: { agents: { 74: { ...AGENT, isRunning: false } } },
  drivingRunIDs: { drivingRunIDs: [1, 3] },
  waitingForCapacity: { waitingForCapacity: [3] },
  usageRevision: { usageRevision: 8 },
  hostName: { environment: { ...FULL.environment, hostName: 'Laptop' } },
  agyModels: { environment: { ...FULL.environment, agyModels: [] } },
  autoFailover: { environment: { ...FULL.environment, autoFailover: true } },
  providerLimits: { providerLimits: {} },
  claudeModelVersions: { claudeModelVersions: { opus: 'claude-opus-6' } },
  mergeQueue: { mergeQueue: [{ taskId: 7, position: 2 }] },
  hostHealth: { hostHealth: null },
  finishProgress: { finishProgress: [] },
  spend: { spend: { weekUSD: 11, monthUSD: 40 } },
  planLimits: { planLimits: undefined },
  planAlerts: { planAlerts: [{ id: 'alert-2', threshold: 25 }] },
  planLimitGuards: { planLimitGuards: [{ provider: 'claude', isHolding: false }] },
}

const FIELDS = Object.keys(CHANGES) as (keyof LiveState)[]

let push: (message: object) => void
let received = 0

class FakeSocket {
  readyState = 1
  onopen: (() => void) | null = null
  onmessage: ((event: { data: string }) => void) | null = null
  onclose: (() => void) | null = null
  onerror: (() => void) | null = null

  constructor() {
    push = (message) => this.onmessage?.({ data: JSON.stringify(message) })
  }

  send() {}
  close() {}
}

async function receive(wire: object): Promise<LiveState> {
  const marker = `marker-${++received}`
  push({ live: { _0: wire } })
  push({ welcome: { _0: { daemon: { id: 'd1', name: marker }, protocolVersion: 1 } } })
  await vi.waitFor(() => expect(useApp.getState().daemonName).toBe(marker), { interval: 1 })
  return useApp.getState().live
}

function changedFields(before: LiveState, after: LiveState) {
  return FIELDS.filter((field) => before[field] !== after[field])
}

beforeEach(() => {
  useApp.getState().connect({
    url: 'ws://fake', token: 'tok', readSnapshot: async () => new Map(), socket: () => new FakeSocket() as unknown as WebSocket,
  })
})

describe('empty live state', () => {
  it('has a default for every field', () => {
    expect(emptyLive()).toStrictEqual(EMPTY)
    expect(decodeLive({} as never)).toStrictEqual(EMPTY)
  })

  it('shares no collection between calls', () => {
    const [first, second] = [emptyLive(), emptyLive()]
    const shared = FIELDS.filter((field) => typeof first[field] === 'object' && first[field] !== null && first[field] === second[field])
    expect(shared).toEqual([])
  })
})

describe('receiving live state', () => {
  it('takes every field of the first update', async () => {
    const live = await receive(FULL)
    expect(live).toStrictEqual(decodeLive(FULL as never))
    expect(changedFields(emptyLive(), live)).toEqual(FIELDS)
  })

  it('keeps the same object when nothing changed', async () => {
    const before = await receive(FULL)
    expect(await receive(FULL)).toBe(before)
  })

  it('keeps the initial object for an empty update', async () => {
    const before = useApp.getState().live
    expect(await receive({})).toBe(before)
  })

  it.each(FIELDS)('replaces only %s when only that changed', async (field) => {
    const before = await receive(FULL)
    const wire = { ...FULL, ...CHANGES[field] }
    const after = await receive(wire)
    expect(after).not.toBe(before)
    expect(changedFields(before, after)).toEqual([field])
    expect(after).toStrictEqual(decodeLive(JSON.parse(JSON.stringify(wire))))
  })

  it.each(FIELDS)('takes %s back to its default when the daemon stops sending it', async (field) => {
    const before = await receive(FULL)
    const wire = { ...FULL, ...withoutField(field) }
    const after = await receive(wire)
    expect(changedFields(before, after)).toEqual([field])
    expect(after[field]).toStrictEqual(EMPTY[field])
  })

  it('ignores the order of run ids', async () => {
    const before = await receive(FULL)
    expect(await receive({ ...FULL, drivingRunIDs: [2, 1], waitingForCapacity: [4, 3] })).toBe(before)
  })

  it('treats the same content in another key order as a change', async () => {
    const before = await receive(FULL)
    const after = await receive({ ...FULL, spend: { monthUSD: 40, weekUSD: 10 } })
    expect(changedFields(before, after)).toEqual(['spend'])
  })

  it('compares agents by running, queued and queued message ids only', async () => {
    const before = await receive(FULL)
    expect(await receive({ ...FULL, agents: { 74: { ...AGENT, isStopping: true, queuedMessages: ['Hi'] } } })).toBe(before)
    expect(await receive({ ...FULL, agents: [74, AGENT] })).toBe(before)
    for (const agent of [{ ...AGENT, isQueued: true }, { ...AGENT, queuedMessageIds: [4] }, { ...AGENT, queuedMessageIds: undefined }]) {
      const current = useApp.getState().live
      expect(changedFields(current, await receive({ ...FULL, agents: { 74: agent } }))).toEqual(['agents'])
    }
  })
})

function withoutField(field: keyof LiveState): object {
  const { hostName, agyModels, autoFailover, ...environment } = FULL.environment
  const kept = { hostName, agyModels, autoFailover, [field]: undefined }
  return field in FULL.environment ? { environment: { ...environment, ...kept } } : { [field]: undefined }
}
