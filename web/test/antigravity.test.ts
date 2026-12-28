import { describe, expect, it } from 'vitest'
import { modelSupportsEffort, modelTitle } from '../src/format'
import { decodeLive } from '../src/protocol'

describe('Antigravity support in web client', () => {
  it('decodes discovered agyModels from daemon live state', () => {
    const live = decodeLive({
      agents: {},
      drivingRunIDs: [],
      waitingForCapacity: [],
      usageRevision: 1,
      environment: {
        hostName: 'mac.local',
        homeDirectory: '/Users/dev',
        providerReady: true,
        agyPath: '/Users/dev/.local/bin/agy',
        agyModels: [
          { id: 'agy:gemini-4-neon-high', title: 'Gemini 4 Neon (High)', detail: '', providerID: 'antigravity' },
          { id: 'agy:gemini-5-nova-high', title: 'Gemini 5 Nova (High)', detail: '', providerID: 'antigravity' },
        ],
      },
      mcpReady: true,
      startedAt: '2026-12-10T00:00:00Z',
    })
    expect(live.agyModels).toHaveLength(2)
    expect(modelTitle('agy:gemini-5-nova-high', live.agyModels)).toBe('Gemini 5 Nova (High)')
  })

  it('formats known Claude and Antigravity model IDs cleanly', () => {
    expect(modelTitle('opus')).toBe('Opus 5.5')
    expect(modelTitle('agy:gemini-4-neon-high')).toBe('Gemini 4 Neon (High)')
    expect(modelTitle('gemini-pro-orchestrator-neon')).toBe('Orchestrator (Neon)')
    expect(modelTitle('agy:claude-opus-5-5-high')).toBe('Claude Opus 5.5 (High)')
    expect(modelTitle('agy:gemini-future-model')).toBe('gemini-future-model')
  })

  it('only enables separate effort display for Claude models', () => {
    expect(modelSupportsEffort('opus')).toBe(true)
    expect(modelSupportsEffort('claude-sonnet-5-5')).toBe(true)
    expect(modelSupportsEffort(null)).toBe(true)
    expect(modelSupportsEffort('agy:gemini-4-neon-high')).toBe(false)
    expect(modelSupportsEffort('gemini-4-hydrogen-low')).toBe(false)
  })
})
