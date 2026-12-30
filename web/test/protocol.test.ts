import { describe, expect, it } from 'vitest'
import { AGENT_CLIS_CHECK, AGENT_CLIS_LIST, AGENT_CLIS_UPDATE, APP_RESTART, agentCLIsFromEvent, appInstancesFromEvent, envChangedFromEvent, decodeJSONData, decodeLive, decodeMessage, encodeJSONData, encodeMessage, type AppCommandResponses, type DaemonEvent } from '../src/protocol'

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

  it('decodes the agentCLIs event and keeps the frozen command names', () => {
    const wire = '{"event":{"_0":{"agentCLIs":{"agents":[{"provider":"claude","name":"Claude Code","installedVersion":"2.1.345","latestVersion":"2.1.358","updateAvailable":true,"state":"idle","checkedAt":"2027-01-15T08:00:00Z"},{"provider":"antigravity","name":"Antigravity","installedVersion":"1.6.6","updateAvailable":false,"state":"updating"}]}}}}'
    const decoded = decodeMessage(wire)
    expect(decoded.kind).toBe('event')
    const agents = agentCLIsFromEvent(decoded.value as DaemonEvent)
    expect(agents?.map((agent) => agent.provider)).toEqual(['claude', 'antigravity'])
    expect(agents?.[0].updateAvailable).toBe(true)
    expect(agents?.[1].latestVersion).toBeUndefined()
    expect(agentCLIsFromEvent({ specFeedbackSent: { taskId: 1 } })).toBeNull()
    expect([AGENT_CLIS_LIST, AGENT_CLIS_CHECK, AGENT_CLIS_UPDATE]).toEqual(['agentCLIs.list', 'agentCLIs.check', 'agentCLIs.update'])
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

  it('decodes an app’s framework, memory and last log, and leaves them out for older daemons', () => {
    const wire = '{"event":{"_0":{"app.instances":{"projectId":4,"instances":[{"projectId":4,"name":"web","command":"npm run dev","directory":"/tmp/x","state":"running","ports":[5173],"framework":"Vite","memoryBytes":73400320,"lastLog":{"date":"2027-01-15T08:00:00Z","text":"ready in 312 ms","isError":false}},{"projectId":4,"name":"old","command":"make","directory":"/tmp/x","state":"stopped","ports":[]}]}}}}'
    const [web, old] = appInstancesFromEvent(decodeMessage(wire).value as DaemonEvent)?.instances ?? []
    expect(web).toMatchObject({ framework: 'Vite', memoryBytes: 73400320, lastLog: { date: '2027-01-15T08:00:00Z', text: 'ready in 312 ms', isError: false } })
    expect([old.framework, old.memoryBytes, old.lastLog]).toEqual([undefined, undefined, undefined])
  })

  it('keeps the frozen app.restart command and its response', () => {
    const restarted: AppCommandResponses[typeof APP_RESTART] = { projectId: 4, name: 'web', command: 'npm run dev', directory: '/tmp/x', state: 'starting', ports: [] }
    expect(APP_RESTART).toBe('app.restart')
    expect(decodeJSONData(encodeJSONData(restarted))).toEqual(restarted)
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
