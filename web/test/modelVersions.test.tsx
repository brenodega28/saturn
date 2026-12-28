import { screen, waitFor } from '@testing-library/react'
import { afterEach, describe, expect, it } from 'vitest'
import type { FixtureServer } from './fixtureServer'
import { CLAUDE_FULL_NAMES, DEFAULT_ALIAS_VERSIONS, displayTitle, mergedAliasVersions, modelTitle } from '../src/format'
import { decodeLive } from '../src/protocol'
import { renderApp, startFixture } from './helpers'

const baseLive = {
  agents: {},
  drivingRunIDs: [],
  waitingForCapacity: [],
  usageRevision: 1,
  environment: { hostName: 'mac.local', homeDirectory: '/Users/dev', providerReady: true },
  mcpReady: true,
  startedAt: '2026-12-10T00:00:00Z',
}

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

describe('displayTitle', () => {
  it('formats claude ids as Family major.minor', () => {
    expect(displayTitle('claude-opus-5-5')).toBe('Opus 5.5')
    expect(displayTitle('claude-fable-5-2')).toBe('Fable 5.2')
    expect(displayTitle('claude-opus-5-6-20261201')).toBe('Opus 5.6')
  })

  it('shows the raw id when the format is not recognised', () => {
    expect(displayTitle('claude-foo')).toBe('claude-foo')
    expect(displayTitle('something')).toBe('something')
  })

  it('lists pinned names that all format', () => {
    expect(CLAUDE_FULL_NAMES.map(displayTitle)).toEqual(['Fable 5.2', 'Opus 5.5', 'Sonnet 5.5', 'Haiku 5.5'])
  })
})

describe('mergedAliasVersions and modelTitle', () => {
  it('lets overrides win over defaults', () => {
    expect(mergedAliasVersions()).toEqual(DEFAULT_ALIAS_VERSIONS)
    expect(mergedAliasVersions({ opus: 'claude-opus-5-6' })).toEqual({ ...DEFAULT_ALIAS_VERSIONS, opus: 'claude-opus-5-6' })
  })

  it('titles aliases with and without an override', () => {
    expect(modelTitle('opus')).toBe('Opus 5.5')
    expect(modelTitle('opus', undefined, { opus: 'claude-opus-5-6' })).toBe('Opus 5.6')
    expect(modelTitle(null, undefined, { opus: 'claude-opus-5-6' })).toBe('Opus 5.6')
    expect(modelTitle(null)).toBe('Opus 5.5')
    expect(modelTitle('fable')).toBe('Fable 5.2')
    expect(modelTitle('claude-sonnet-5-5')).toBe('Sonnet 5.5')
    expect(modelTitle('claude-foo')).toBe('claude-foo')
  })

  it('keeps Antigravity titles for claude-named agy ids', () => {
    expect(modelTitle('agy:claude-opus-5-5-high', undefined, { opus: 'claude-opus-5-6' })).toBe('Claude Opus 5.5 (High)')
  })
})

describe('protocol decode', () => {
  it('defaults claudeModelVersions to empty', () => {
    expect(decodeLive(baseLive).claudeModelVersions).toEqual({})
  })

  it('decodes claudeModelVersions', () => {
    expect(decodeLive({ ...baseLive, claudeModelVersions: { opus: 'claude-opus-5-6' } }).claudeModelVersions).toEqual({ opus: 'claude-opus-5-6' })
  })
})

describe('Composer with observed versions', () => {
  it('shows Opus 5.6 in the model picker when the daemon reports an override', async () => {
    server = await startFixture()
    await renderApp(server, 1)
    expect(screen.getByRole('combobox', { name: 'Model' })).toHaveDisplayValue('Opus 5.5')
    server.pushLive({ ...baseLive, claudeModelVersions: { opus: 'claude-opus-5-6' } })
    await waitFor(() => expect(screen.getByRole('combobox', { name: 'Model' })).toHaveDisplayValue('Opus 5.6'))
  })
})
