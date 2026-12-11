import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { healthSummary, hourMinute, machineName, machineRow } from '../src/health'
import type { HostHealth, LiveStateWire } from '../src/protocol'
import { decodeLive, emptyLive } from '../src/protocol'
import { useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const HEALTH: HostHealth = {
  cpuPercent: 33.6, load1: 31, load5: 29, cores: 10, memoryPercent: 70.6, memoryPressure: 'critical',
  diskPercent: 92.2, diskFreeBytes: 34_000_000_000, level: 'red',
  problems: ['Disk 92% used (34 GB free)', 'Memory pressure: critical', 'Load 31 on 10 cores for 6 min'], sampledAt: '2026-12-10T21:13:00Z',
}

const BASE: LiveStateWire = {
  drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3, mcpReady: true, startedAt: '2026-11-25T09:00:00Z',
  environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true }, agents: [],
}

describe('machine health', () => {
  it('passes hostHealth through decodeLive and defaults to null for older daemons', () => {
    expect(decodeLive({ ...BASE, hostHealth: HEALTH }).hostHealth).toEqual(HEALTH)
    expect(decodeLive(BASE).hostHealth).toBeNull()
    expect(emptyLive().hostHealth).toBeNull()
  })

  it('builds the row from the daemon’s verdict', () => {
    const live = decodeLive({ ...BASE, hostHealth: HEALTH })
    expect(machineRow(live, 'online', null)).toEqual({
      name: 'studio', level: 'red', summary: 'CPU 34% · Load 31/10 · RAM 71% (pressure) · Disk 92%', problems: HEALTH.problems,
    })
    const healthy = decodeLive({ ...BASE, hostHealth: { ...HEALTH, level: 'green', problems: [] } })
    expect(machineRow(healthy, 'online', null).problems).toEqual(['Healthy'])
    expect(machineRow(decodeLive(BASE), 'online', null).level).toBeNull()
  })

  it('shows load over cores and marks RAM under memory pressure', () => {
    const server = { ...HEALTH, cpuPercent: 77, load1: 14, memoryPercent: 21, memoryPressure: 'normal' as const, diskPercent: 54 }
    expect(healthSummary(server)).toBe('CPU 77% · Load 14/10 · RAM 21% · Disk 54%')
    expect(healthSummary({ ...server, memoryPressure: 'warn', memoryPercent: 60 })).toBe('CPU 77% · Load 14/10 · RAM 60% (pressure) · Disk 54%')
    expect(healthSummary({ ...server, memoryPressure: 'critical' })).toBe('CPU 77% · Load 14/10 · RAM 21% (pressure) · Disk 54%')
    expect(healthSummary({ ...server, load1: 3.24, cores: 8 })).toBe('CPU 77% · Load 3.2/8 · RAM 21% · Disk 54%')
  })

  it('turns red with the time the socket went down', () => {
    const live = decodeLive({ ...BASE, hostHealth: { ...HEALTH, level: 'green', problems: [] } })
    const since = new Date(2026, 11, 10, 9, 5)
    expect(machineRow(live, 'offline', since)).toEqual({ name: 'studio', level: 'red', summary: 'Offline', problems: ['Offline since 09:05'] })
    expect(machineRow(live, 'connecting', null).level).toBeNull()
    expect(hourMinute(new Date(2026, 11, 10, 21, 13))).toBe('21:13')
    expect(machineName('', 'Dev Mac')).toBe('Dev Mac')
  })

  it('shows the serving daemon at the top of the chats drawer and marks it offline when the socket drops', async () => {
    server = await startFixture()
    await renderApp(server)
    server.pushLive({ ...BASE, hostHealth: HEALTH })
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const machines = await screen.findByRole('region', { name: 'Machines' })
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    const general = within(drawer).getByRole('button', { name: /^General, all projects/ })
    expect(machines.compareDocumentPosition(general) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy()
    const row = await within(machines).findByRole('button', { name: 'studio, CPU 34% · Load 31/10 · RAM 71% (pressure) · Disk 92%, unhealthy' })
    expect(row).toHaveAttribute('aria-expanded', 'true')
    expect(within(machines).getByText('Disk 92% used (34 GB free)')).toBeInTheDocument()
    await user.click(row)
    expect(within(machines).queryByText('Disk 92% used (34 GB free)')).toBeNull()

    server.pushLive({ ...BASE, hostHealth: { ...HEALTH, level: 'green', problems: [] } })
    const green = await within(machines).findByRole('button', { name: /, healthy$/ })
    expect(within(machines).queryByText('Healthy')).toBeNull()
    await user.click(green)
    expect(within(machines).getByText('Healthy')).toBeInTheDocument()

    const before = new Date()
    server.dropAll()
    await waitFor(() => expect(useApp.getState().status).not.toBe('online'))
    const offline = await within(machines).findByRole('button', { name: 'studio, Offline, unhealthy' })
    expect(offline).toBeInTheDocument()
    const since = useApp.getState().offlineSince!
    expect(since.getTime()).toBeGreaterThanOrEqual(before.getTime() - 1000)
    expect(within(machines).getByText(`Offline since ${hourMinute(since)}`)).toBeInTheDocument()

    await waitFor(() => expect(useApp.getState().status).toBe('online'), { timeout: 3000 })
    expect(useApp.getState().offlineSince).toBeNull()
  })
})
