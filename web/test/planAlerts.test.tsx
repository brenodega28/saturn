import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { PlanAlertToasts, TOAST_LIFETIME_MS } from '../src/components/PlanAlertToasts'
import {
  NOTIFICATIONS_ASKED_KEY, SEEN_RETENTION_MS, alertBody, alertTitle, notifyInBrowser, readSeen, seenKey, shouldOfferNotifications, takeUnseen,
  takeUnseenStored,
} from '../src/planAlerts'
import type { PlanLimitAlert } from '../src/protocol'
import { decodeLive, emptyLive } from '../src/protocol'
import { useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

const CLAUDE_25: PlanLimitAlert = {
  id: 'claude-session-25-1797026400', provider: 'claude', window: 'session', threshold: 25, utilization: 27,
  resetsAt: '2026-12-10T22:00:00Z', at: '2026-12-10T19:12:00Z',
}
const CLAUDE_50: PlanLimitAlert = { ...CLAUDE_25, id: 'claude-session-50-1797026400', threshold: 50, utilization: 52.4 }
const AGY_WEEK: PlanLimitAlert = {
  id: 'antigravity-week-75-none', provider: 'antigravity', window: 'week', threshold: 75, utilization: 80, at: '2026-12-10T19:30:00Z',
}

class FakeNotification {
  static permission: NotificationPermission = 'default'
  static requestPermission = vi.fn(async () => { FakeNotification.permission = 'granted'; return FakeNotification.permission })
  static shown: { title: string; options?: NotificationOptions }[] = []
  constructor(title: string, options?: NotificationOptions) {
    FakeNotification.shown.push({ title, options })
  }
}

function stubNotifications(permission: NotificationPermission) {
  FakeNotification.permission = permission
  FakeNotification.shown = []
  vi.stubGlobal('Notification', FakeNotification)
}

function showAlerts(alerts: PlanLimitAlert[], daemonID = 'daemon-a', hostName = 'studio.local') {
  act(() => useApp.setState({ daemonID, live: { ...emptyLive(), hostName, planAlerts: alerts } }))
}

let server: FixtureServer | undefined

afterEach(async () => {
  vi.unstubAllGlobals()
  vi.useRealTimers()
  await server?.stop()
  server = undefined
})

describe('plan alert text', () => {
  it('names the provider, window and threshold like the Mac notification', () => {
    expect(alertTitle(CLAUDE_25)).toBe('Claude session limit at 25%')
    expect(alertTitle(AGY_WEEK)).toBe('Antigravity weekly limit at 75%')
    expect(alertBody(CLAUDE_50)).toMatch(/^52% used · resets \d{1,2}:00$/)
    expect(alertBody(AGY_WEEK)).toBe('80% used')
  })
})

describe('seen alert ids', () => {
  it('returns each alert once and forgets ids after three days', () => {
    const now = Date.parse('2026-12-11T12:00:00Z')
    const first = takeUnseen([CLAUDE_25], {}, now)
    expect(first.unseen).toEqual([CLAUDE_25])
    const second = takeUnseen([CLAUDE_25, CLAUDE_50], first.seen, now + 1000)
    expect(second.unseen).toEqual([CLAUDE_50])
    const stale = takeUnseen([], { old: now - SEEN_RETENTION_MS, fresh: now - 1000 }, now)
    expect(Object.keys(stale.seen)).toEqual(['fresh'])
  })

  it('keeps seen ids per daemon in localStorage and survives garbage', () => {
    expect(takeUnseenStored([CLAUDE_25], 'daemon-a')).toEqual([CLAUDE_25])
    expect(takeUnseenStored([CLAUDE_25], 'daemon-a')).toEqual([])
    expect(takeUnseenStored([CLAUDE_25], 'daemon-b')).toEqual([CLAUDE_25])
    localStorage.setItem(seenKey('daemon-c'), 'not json')
    expect(readSeen('daemon-c')).toEqual({})
    expect(takeUnseenStored([CLAUDE_25], 'daemon-c')).toEqual([CLAUDE_25])
  })
})

describe('browser notifications', () => {
  it('posts a notification only when permission is granted', () => {
    stubNotifications('granted')
    expect(notifyInBrowser(CLAUDE_25, 'Studio', 'daemon-a')).toBe(true)
    expect(FakeNotification.shown[0].title).toBe('Claude session limit at 25%')
    expect(FakeNotification.shown[0].options?.body).toMatch(/^Studio · 27% used/)
    expect(FakeNotification.shown[0].options?.tag).toBe('plan-daemon-a-claude-session-25-1797026400')
    stubNotifications('denied')
    expect(notifyInBrowser(CLAUDE_25, 'Studio', 'daemon-a')).toBe(false)
    vi.stubGlobal('Notification', undefined)
    expect(notifyInBrowser(CLAUDE_25, 'Studio', 'daemon-a')).toBe(false)
  })

  it('offers to turn notifications on only while the browser has not been asked', () => {
    stubNotifications('default')
    expect(shouldOfferNotifications()).toBe(true)
    localStorage.setItem(NOTIFICATIONS_ASKED_KEY, '1')
    expect(shouldOfferNotifications()).toBe(false)
    localStorage.clear()
    stubNotifications('denied')
    expect(shouldOfferNotifications()).toBe(false)
  })
})

describe('plan alert toasts', () => {
  it('uses browser notifications instead of toasts when granted', () => {
    stubNotifications('granted')
    render(<PlanAlertToasts />)
    showAlerts([CLAUDE_25, AGY_WEEK])
    expect(FakeNotification.shown.map((item) => item.title)).toEqual(['Claude session limit at 25%', 'Antigravity weekly limit at 75%'])
    expect(screen.queryByRole('region', { name: 'Plan limit alerts' })).toBeNull()
  })

  it('falls back to toasts, shows each alert once and offers notifications once', async () => {
    stubNotifications('default')
    vi.useFakeTimers()
    render(<PlanAlertToasts />)
    showAlerts([CLAUDE_25])
    const region = screen.getByRole('region', { name: 'Plan limit alerts' })
    expect(within(region).getByRole('status').textContent).toContain('Claude session limit at 25%')
    expect(within(region).getByRole('status').textContent).toContain('studio · 27% used')

    showAlerts([CLAUDE_25, CLAUDE_50])
    expect(within(region).getAllByRole('status')).toHaveLength(2)
    showAlerts([CLAUDE_25, CLAUDE_50])
    expect(within(region).getAllByRole('status')).toHaveLength(2)

    fireEvent.click(within(region).getByRole('button', { name: 'Dismiss Claude session limit at 25%' }))
    expect(within(region).getAllByRole('status')).toHaveLength(1)
    act(() => { vi.advanceTimersByTime(TOAST_LIFETIME_MS) })
    expect(within(region).queryAllByRole('status')).toHaveLength(0)

    await act(async () => { fireEvent.click(within(region).getByRole('button', { name: 'Turn on' })) })
    expect(FakeNotification.requestPermission).toHaveBeenCalledOnce()
    expect(screen.queryByRole('region', { name: 'Plan limit alerts' })).toBeNull()
    expect(shouldOfferNotifications()).toBe(false)
  })

  it('remembers Not now and still shows later alerts as toasts', () => {
    stubNotifications('default')
    const { unmount } = render(<PlanAlertToasts />)
    showAlerts([CLAUDE_25])
    fireEvent.click(screen.getByRole('button', { name: 'Not now' }))
    unmount()
    render(<PlanAlertToasts />)
    showAlerts([CLAUDE_25, AGY_WEEK])
    expect(screen.getAllByRole('status').map((item) => item.textContent)).toEqual([expect.stringContaining('Antigravity weekly limit at 75%')])
    expect(screen.queryByRole('button', { name: 'Not now' })).toBeNull()
  })

  it('treats each paired machine’s alerts separately', () => {
    stubNotifications('denied')
    const { unmount } = render(<PlanAlertToasts />)
    showAlerts([CLAUDE_25], 'daemon-a', 'studio.local')
    unmount()
    render(<PlanAlertToasts />)
    showAlerts([CLAUDE_25], 'daemon-b', 'build-box.local')
    expect(screen.getByRole('status').textContent).toContain('build-box · 27% used')
  })
})

describe('plan alerts from the daemon', () => {
  it('decodes planAlerts and older daemons without them', () => {
    const base = { agents: [], drivingRunIDs: [], waitingForCapacity: [], usageRevision: 0, mcpReady: true, startedAt: '2026-12-10T00:00:00Z', environment: { hostName: 'mac', homeDirectory: '/', providerReady: true } }
    expect(decodeLive({ ...base, planAlerts: [CLAUDE_25] } as never).planAlerts).toEqual([CLAUDE_25])
    expect(decodeLive(base as never).planAlerts).toEqual([])
  })

  it('shows a toast when the connected daemon publishes a new alert', async () => {
    stubNotifications('denied')
    server = await startFixture()
    await renderApp(server)
    const base = { drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3, mcpReady: true, startedAt: '2026-11-25T09:00:00Z', environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true }, agents: [] }
    server.pushLive({ ...base, planAlerts: [CLAUDE_25] })
    const toast = (await screen.findByText('Claude session limit at 25%')).closest('[role="status"]')
    expect(toast?.textContent).toContain('studio · 27% used')
    server.pushLive({ ...base, planAlerts: [CLAUDE_25, CLAUDE_50] })
    await screen.findByText('Claude session limit at 50%')
    expect(screen.getAllByText(/^Claude session limit at/)).toHaveLength(2)
  })
})
