import { describe, expect, it } from 'vitest'
import { appInstancesFromEvent, envChangedFromEvent, decodeJSONData, decodeLive, decodeMessage, encodeJSONData, encodeMessage, type DaemonEvent } from '../src/protocol'

describe('protocol', () => {
  it('encodes enum cases the way Swift’s synthesized Codable does', () => {
    expect(JSON.parse(encodeMessage('hello', { clientID: 'A', protocolVersion: 1, lastSeq: 4 }))).toEqual({ hello: { _0: { clientID: 'A', protocolVersion: 1, lastSeq: 4 } } })
    expect(JSON.parse(encodeMessage('bye', undefined))).toEqual({ bye: {} })
  })

  it('decodes payloads and base64 command data', () => {
    const decoded = decodeMessage('{"result":{"_0":{"id":"X","ok":"eyJhIjoxfQ=="}}}')
    expect(decoded.kind).toBe('result')
    expect(decodeJSONData((decoded.value as { ok: string }).ok)).toEqual({ a: 1 })
    expect(decodeJSONData(encodeJSONData({ chatID: 3, text: 'hé' }))).toEqual({ chatID: 3, text: 'hé' })
    expect(decodeMessage('{"bye":{}}').kind).toBe('bye')
  })

  it('decodes the spec feedback sent event', () => {
    const decoded = decodeMessage('{"event":{"_0":{"specFeedbackSent":{"taskId":42}}}}')
    expect(decoded.kind).toBe('event')
    expect(decoded.value).toEqual({ specFeedbackSent: { taskId: 42 } })
  })

  it('reads live agents in both dictionary encodings', () => {
    const agent = { isRunning: true, isStopping: false, isQueued: false, canResume: false, isSettingUp: false, setupFailed: false, isUpdatingMemory: false, queuedMessages: [] }
    const base = { drivingRunIDs: [1], waitingForCapacity: [], usageRevision: 0, environment: { hostName: 'h', homeDirectory: '/', providerReady: true }, mcpReady: true, startedAt: '' }
    expect(decodeLive({ ...base, agents: [74, agent] }).agents.get(74)?.isRunning).toBe(true)
    expect(decodeLive({ ...base, agents: { '74': agent } }).agents.get(74)?.isRunning).toBe(true)
  })

  it('decodes the app.instances event', () => {
    const wire = '{"event":{"_0":{"app.instances":{"projectId":4,"instances":[{"projectId":4,"name":"web","command":"npm run dev","directory":"/tmp/x","branch":"main","state":"running","ports":[5173],"startedAt":"1970-01-01T00:00:00Z"}]}}}}'
    const decoded = decodeMessage(wire)
    expect(decoded.kind).toBe('event')
    const event = appInstancesFromEvent(decoded.value as DaemonEvent)
    expect(event?.projectId).toBe(4)
    expect(event?.instances[0]).toMatchObject({ name: 'web', state: 'running', ports: [5173], startedAt: '1970-01-01T00:00:00Z' })
    expect(appInstancesFromEvent({ shuttingDown: {} })).toBeNull()
  })

  it('decodes the env.changed event without any value', () => {
    const wire = '{"event":{"_0":{"env.changed":{"projectId":4,"variables":[{"name":"API_TOKEN","hasValue":false,"requested":true,"requestedBy":"Pilot 7","reason":"Calls the API","requestedAt":"2027-01-15T08:00:00Z"}]}}}}'
    const decoded = decodeMessage(wire)
    expect(decoded.kind).toBe('event')
    const event = envChangedFromEvent(decoded.value as DaemonEvent)
    expect(event?.projectId).toBe(4)
    expect(event?.variables[0]).toEqual({ name: 'API_TOKEN', hasValue: false, requested: true, requestedBy: 'Pilot 7', reason: 'Calls the API', requestedAt: '2027-01-15T08:00:00Z' })
    expect(envChangedFromEvent({ shuttingDown: {} })).toBeNull()
  })
})
