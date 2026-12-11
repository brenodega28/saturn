import { fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, describe, expect, it } from 'vitest'
import type { PlanLimits } from '../src/protocol'
import { decodeLive, emptyLive } from '../src/protocol'
import { SpendLimitsPanel, percent, quotaGroups, replicaMonthSpend, replicaWeekSpend, resetText, weekStart } from '../src/screens/SpendLimitsPanel'
import type { FixtureServer } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

const LIMITS: PlanLimits = {
  claude: { session: { utilization: 27, resetsAt: '2026-12-10T22:00:00Z' }, week: { utilization: 41.6 }, needsSignIn: false },
  antigravity: {
    quotas: [
      { group: 'Gemini Models', window: 'weekly', remaining: 74, resetsAt: '2026-12-17T19:40:07Z' },
      { group: 'Gemini Models', window: 'fiveHour', remaining: 1, resetsAt: '2026-12-11T00:40:07Z' },
      { group: 'Claude and GPT models', window: 'weekly', remaining: 100 },
      { group: 'Claude and GPT models', window: 'fiveHour', remaining: 100 },
    ],
    needsSignIn: false,
    notInstalled: false,
  },
  updatedAt: '2026-12-10T12:00:00Z',
}

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

describe('Spend & limits helpers', () => {
  it('groups quotas by group in order', () => {
    const groups = quotaGroups(LIMITS.antigravity!.quotas)
    expect(groups.map((group) => group.name)).toEqual(['Gemini Models', 'Claude and GPT models'])
    expect(groups[0].fiveHour?.remaining).toBe(1)
    expect(groups[0].weekly?.remaining).toBe(74)
  })

  it('formats percents and reset times', () => {
    expect(percent(41.6)).toBe('42%')
    expect(percent(Number.NaN)).toBe('0%')
    expect(resetText(undefined, false)).toBeNull()
    expect(resetText('garbage', false)).toBeNull()
    expect(resetText('2026-12-17T19:40:07Z', true)).toMatch(/^resets \w{3} \d{1,2}:40$/)
  })

  it('sums replica usage from Monday and from the first of the month', () => {
    const now = new Date(2026, 11, 10, 12)
    expect(weekStart(now)).toEqual(new Date(2026, 11, 7))
    const usage = [
      { costUSD: 5, recordedAt: new Date(2026, 11, 8) },
      { costUSD: 7, recordedAt: new Date(2026, 11, 2) },
      { costUSD: 100, recordedAt: new Date(2026, 10, 28) },
      { costUSD: 1, recordedAt: null },
    ]
    expect(replicaWeekSpend(usage, now)).toBe(5)
    expect(replicaMonthSpend(usage, now)).toBe(12)
  })

  it('decodes spend and planLimits, and older daemons without them', () => {
    const base = { agents: [], drivingRunIDs: [], waitingForCapacity: [], usageRevision: 0, mcpReady: true, startedAt: '2026-12-10T00:00:00Z', environment: { hostName: 'mac', homeDirectory: '/', providerReady: true } }
    const live = decodeLive({ ...base, spend: { weekUSD: 257, monthUSD: 400 }, planLimits: LIMITS } as never)
    expect(live.spend).toEqual({ weekUSD: 257, monthUSD: 400 })
    expect(live.planLimits?.antigravity?.quotas).toHaveLength(4)
    const older = decodeLive(base as never)
    expect(older.spend).toBeNull()
    expect(older.planLimits).toBeNull()
    expect(emptyLive().planLimits).toBeNull()
  })
})

describe('Spend & limits panel', () => {
  it('shows the Mac row, Claude used and Antigravity left', () => {
    render(<SpendLimitsPanel name="studio.local" weekUSD={257} monthUSD={642} limits={LIMITS} onClose={() => {}} />)
    const panel = screen.getByRole('dialog', { name: 'Spend & limits' })
    expect(within(panel).getByRole('region', { name: 'Spend' }).textContent).toContain('studio.local$257$642')
    const claude = within(panel).getByRole('region', { name: 'Claude' })
    expect(claude.textContent).toContain('5-hour27% used')
    expect(claude.textContent).toContain('Weekly42% used')
    const gemini = within(panel).getByRole('group', { name: 'Gemini Models' })
    expect(gemini.textContent).toContain('5-hour1% left')
    expect(gemini.textContent).toContain('Weekly74% left')
    expect(within(panel).getByRole('group', { name: 'Claude and GPT models' }).textContent).toContain('100% left')
  })

  it('says Not signed in and Not installed instead of errors', () => {
    render(<SpendLimitsPanel name="mac" weekUSD={0} monthUSD={0}
      limits={{ claude: { needsSignIn: true }, antigravity: { quotas: [], needsSignIn: false, notInstalled: true }, updatedAt: '2026-12-10T12:00:00Z' }} onClose={() => {}} />)
    expect(screen.getByRole('region', { name: 'Claude' }).textContent).toContain('Not signed in')
    expect(screen.getByRole('region', { name: 'Antigravity' }).textContent).toContain('Not installed')
  })

  it('says Needs keychain access when the daemon cannot read the Claude login', () => {
    render(<SpendLimitsPanel name="mac" weekUSD={0} monthUSD={0}
      limits={{ claude: { needsSignIn: false, needsKeychainAccess: true }, updatedAt: '2026-12-10T12:00:00Z' }} onClose={() => {}} />)
    expect(screen.getByRole('region', { name: 'Claude' }).textContent).toContain('Needs keychain access')
  })

  it('opens from the drawer footer with the daemon’s spend and limits', async () => {
    server = await startFixture()
    await renderApp(server)
    const base = { drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3, mcpReady: true, startedAt: '2026-11-25T09:00:00Z', environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true }, agents: [] }
    server.pushLive({ ...base, spend: { weekUSD: 257, monthUSD: 642 }, planLimits: LIMITS })
    fireEvent.click(screen.getByRole('button', { name: 'Open chats' }))
    const footer = await screen.findByRole('button', { name: 'Spend & limits, $257 this week' })
    fireEvent.click(footer)
    const panel = await screen.findByRole('dialog', { name: 'Spend & limits' })
    expect(within(panel).getByRole('region', { name: 'Spend' }).textContent).toContain('$257$642')
    expect(within(panel).getByRole('region', { name: 'Claude' }).textContent).toContain('27% used')
    fireEvent.click(within(panel).getByRole('button', { name: 'Close spend and limits' }))
    expect(screen.queryByRole('dialog', { name: 'Spend & limits' })).toBeNull()
  })
})
