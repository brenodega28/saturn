import { act, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { DEMO_REPORT_TEXT, DEMO_TOP_APPS, demoDetail, demoReport } from '../scripts/machine-demo.mjs'
import { bars, checkProgress, formatBytes, resourceCards, tone } from '../src/machine'
import type { DaemonEvent, MachineDetail } from '../src/protocol'
import { diagnosticsFromEvent } from '../src/protocol'
import { useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
  useApp.setState({ machineOpen: false, machine: null })
})

const detail = (overrides: Partial<MachineDetail> = {}) => demoDetail(overrides)

async function openMachine(machine: MachineDetail = detail(), extra: Record<string, () => unknown> = {}) {
  server = await startFixture({ 'machine.detail': () => machine, 'machine.runDiagnostics': () => demoReport(9), ...extra })
  await renderApp(server)
  const user = userEvent.setup()
  await user.click(screen.getByRole('button', { name: 'Open chats' }))
  await user.click(await within(await screen.findByRole('region', { name: 'Machines' })).findByRole('button'))
  const dialog = await screen.findByRole('dialog', { name: 'Machine' })
  await within(dialog).findByRole('heading', { name: 'Studio' })
  return { user, dialog }
}

describe('machine helpers', () => {
  it('colours values amber from 55% and red from 80%', () => {
    expect([tone(54), tone(55), tone(79), tone(80)]).toEqual(['', 'warm', 'warm', 'hot'])
    const cards = resourceCards(detail())
    expect(cards.map((card) => [card.label, card.tone])).toEqual([['CPU', 'warm'], ['Memory', 'warm'], ['Disk', ''], ['Network', '']])
    expect(cards.every((card) => card.bars.length === 24)).toBe(true)
  })

  it('folds history into 24 bars and pads short history', () => {
    expect(bars(Array.from({ length: 120 }, (_, index) => index))).toHaveLength(24)
    expect(bars([50])).toHaveLength(24)
    expect(bars([])).toEqual(Array(24).fill(0))
    expect(formatBytes(6_100_000_000)).toBe('6.1 GB')
  })

  it('counts finished checks', () => {
    const progress = checkProgress(demoReport(5))
    expect(progress).toMatchObject({ finished: 5, total: 9 })
    expect(progress.current?.id).toBe('memory')
  })
})

describe('machine protocol', () => {
  it('reads diagnostics from the live event in both encodings', () => {
    const report = demoReport(3)
    expect(diagnosticsFromEvent({ machineDiagnostics: { _0: report } } as DaemonEvent)).toEqual(report)
    expect(diagnosticsFromEvent({ machineDiagnostics: report } as DaemonEvent)).toEqual(report)
    expect(diagnosticsFromEvent({ shuttingDown: {} })).toBeNull()
  })
})

describe('Machine screen daemon version', () => {
  it('shows the version and the Update available tag when true', async () => {
    const { dialog } = await openMachine(detail({ daemonVersion: '1.0.0 (a1b2c3d)', daemonUpdateAvailable: true }))
    expect(within(dialog).getByText('1.0.0 (a1b2c3d)')).toBeInTheDocument()
    expect(within(dialog).getByText('Update available')).toBeInTheDocument()
  })

  it('hides the tag when false', async () => {
    const { dialog } = await openMachine(detail({ daemonVersion: '1.0.0 (a1b2c3d)', daemonUpdateAvailable: false }))
    expect(within(dialog).getByText('1.0.0 (a1b2c3d)')).toBeInTheDocument()
    expect(within(dialog).queryByText('Update available')).toBeNull()
  })

  it('hides the tag when absent or null', async () => {
    const { dialog } = await openMachine(detail({ daemonVersion: '1.0.0 (a1b2c3d)', daemonUpdateAvailable: null }))
    expect(within(dialog).queryByText('Update available')).toBeNull()
  })

  it('does not crash when an older daemon sends no version', async () => {
    const { dialog } = await openMachine(detail({ daemonVersion: undefined, daemonUpdateAvailable: undefined }))
    expect(within(dialog).queryByText('Daemon')).toBeNull()
    expect(within(dialog).queryByText('Update available')).toBeNull()
  })
})

describe('Machine screen', () => {
  it('shows the idle machine in one column with every section', async () => {
    const { dialog } = await openMachine()
    expect(within(dialog).getByText('Online · RAM high')).toBeInTheDocument()
    expect(within(dialog).getByText(/This Mac · MacBook Pro/)).toBeInTheDocument()
    expect(within(dialog).queryByRole('button', { name: /terminal/i })).toBeNull()
    expect(within(dialog).queryByRole('button', { name: 'More' })).toBeNull()
    expect(within(dialog).getByRole('button', { name: 'Run again' })).toBeEnabled()
    const resources = within(dialog).getByRole('region', { name: 'Resources' })
    expect(within(resources).getAllByRole('listitem').map((item) => item.getAttribute('aria-label'))).toEqual(['CPU 77%', 'Memory 60%', 'Disk 54%', 'Network 1.5 MB/s'])
    expect(within(dialog).getByText('Last run 2 days ago · all passed')).toBeInTheDocument()
    expect(within(dialog).getByText('missing')).toHaveClass('amber')
    expect(within(dialog).getByText('not running')).toHaveClass('amber')
    expect(within(dialog).queryByRole('button', { name: /stop/i })).toBeNull()
    expect(server!.commands.map((command) => command.name)).toContain('machine.detail')
  })

  it('says nothing is running when no agents run', async () => {
    const { dialog } = await openMachine(detail({ agents: [] }))
    expect(within(dialog).getByText('Nothing running on this machine right now.')).toBeInTheDocument()
  })

  it('opens a project and closes with Back', async () => {
    const { user, dialog } = await openMachine(detail())
    await user.click(within(dialog).getByRole('button', { name: /^monorepo, main/ }))
    expect(useApp.getState().machineOpen).toBe(false)
    expect(server!.commands.map((command) => command.name)).toContain('chat.mainChat')
  })

  it('closes with Back', async () => {
    const { user, dialog } = await openMachine()
    await user.click(within(dialog).getByRole('button', { name: 'Back' }))
    expect(screen.queryByRole('dialog', { name: 'Machine' })).toBeNull()
  })

  it('applies live diagnostics progress, then shows warnings, fixes and the report', async () => {
    const { user, dialog } = await openMachine(detail(), { 'machine.runDiagnostics': () => new Promise(() => undefined) })
    await user.click(within(dialog).getByRole('button', { name: 'Run again' }))
    await waitFor(() => expect(server!.commands.map((command) => command.name)).toContain('machine.runDiagnostics'))
    expect(within(dialog).getByRole('button', { name: /Running diagnostics…/ })).toBeDisabled()

    act(() => server!.pushEvent({ machineDiagnostics: { _0: demoReport(5) } }))
    expect(await within(dialog).findByText(/Checking free disk space… 6 of 9|Checking memory headroom… 6 of 9/)).toBeInTheDocument()

    act(() => server!.pushEvent({ machineDiagnostics: { _0: demoReport(9) } }))
    expect(await within(dialog).findByRole('button', { name: 'Show top apps' })).toBeInTheDocument()
    expect(within(dialog).getByText('Xcode is using 6.1 GB. Quit apps you don’t need.')).toBeInTheDocument()
    expect(within(dialog).getByText('Took 4.8 s')).toBeInTheDocument()
  })

  it('lists top apps inline, starts Docker and copies the report', async () => {
    const fixes: unknown[] = []
    const { user, dialog } = await openMachine(detail({ diagnostics: demoReport(9) }), {
      'machine.fix': (args?: unknown) => { fixes.push(args); return {} },
      'machine.report': () => ({ text: DEMO_REPORT_TEXT }),
    })
    server!.handlers['machine.fix'] = (args: { fixID: string }) => { fixes.push(args.fixID); return args.fixID === 'showTopApps' ? { topApps: DEMO_TOP_APPS } : {} }
    await user.click(within(dialog).getByRole('button', { name: 'Show top apps' }))
    const list = await within(dialog).findByRole('list', { name: 'Top apps by memory' })
    expect(within(list).getByText('Chrome')).toBeInTheDocument()
    await user.click(within(dialog).getByRole('button', { name: 'Open Docker' }))
    await waitFor(() => expect(fixes).toEqual(expect.arrayContaining(['showTopApps', 'openDocker'])))
    await user.click(within(dialog).getByRole('button', { name: 'Copy report' }))
    await waitFor(async () => expect(await navigator.clipboard.readText()).toBe(DEMO_REPORT_TEXT))
    expect(await within(dialog).findByRole('button', { name: 'Copied' })).toBeInTheDocument()
  })

  it('refreshes resources on an interval while open and stops after closing', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] })
    try {
      const { user, dialog } = await openMachine()
      const fetches = () => server!.commands.filter((command) => command.name === 'machine.detail').length
      const before = fetches()
      await act(async () => { vi.advanceTimersByTime(15_000) })
      await act(async () => { await new Promise((resolve) => setTimeout(resolve, 25)) })
      expect(fetches()).toBe(before + 1)
      await user.click(within(dialog).getByRole('button', { name: 'Back' }))
      await act(async () => { vi.advanceTimersByTime(60_000) })
      await act(async () => { await new Promise((resolve) => setTimeout(resolve, 25)) })
      expect(fetches()).toBe(before + 1)
    } finally {
      vi.useRealTimers()
    }
  })

  it('keeps the last-known facts offline and disables Run diagnostics', async () => {
    const { dialog } = await openMachine()
    server!.dropAll()
    await waitFor(() => expect(useApp.getState().status).not.toBe('online'))
    expect(await within(dialog).findByText('Offline')).toBeInTheDocument()
    expect(within(dialog).getByText(/This Mac · MacBook Pro/)).toBeInTheDocument()
    expect(within(dialog).getByRole('button', { name: 'Run again' })).toBeDisabled()
  })
})
