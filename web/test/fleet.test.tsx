import { render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { App } from '../src/App'
import { socketURL } from '../src/connection'
import type { ChatSummary } from '../src/chats'
import { mergeProjectSections, projectSubtitle } from '../src/fleet'
import type { Records } from '../src/records'
import { FLEET_LIST, REMOTE_DEVICE_DENIED_COMMANDS, UNREACHABLE_CLOSE } from '../src/protocol'
import { selectSlices, useApp } from '../src/store'
import { FixtureServer, readFixture, upsert } from './fixtureServer'
import { defaultHandlers, readSnapshot } from './helpers'

const PRIMARY_ID = '0F1C57A5-0000-4000-8000-000000000001'
const FLEET_ID = '7A11CE00-0000-4000-8000-0000000000F1'
const RENAMED: Record<number, string> = { 1: 'orbit', 2: 'relay', 3: 'apogee', 4: 'zenith' }

let primary: FixtureServer | undefined
let fleet: FixtureServer | undefined

afterEach(async () => {
  await primary?.stop()
  await fleet?.stop()
  primary = undefined
  fleet = undefined
})

function fleetLines(): string[] {
  return readFixture('mobile-v6.jsonl').map((line) => {
    const message = JSON.parse(line)
    if (message.welcome) message.welcome._0.daemon = { ...message.welcome._0.daemon, id: FLEET_ID, name: 'macserver' }
    if (message.live) message.live._0.environment = { ...message.live._0.environment, hostName: 'macserver.local' }
    return JSON.stringify(message)
  })
}

async function startMachines() {
  primary = await FixtureServer.start(readFixture('mobile-v6.jsonl'), {
    ...defaultHandlers,
    'fleet.list': () => [
      { destination: 'local', daemon: PRIMARY_ID, state: 'connected' },
      { destination: 'dev@macserver', name: 'macserver', daemon: FLEET_ID, state: 'connected' },
      { destination: 'dev@offbox', state: 'disconnected', error: 'Connection refused' },
    ],
  })
  fleet = await FixtureServer.start(fleetLines(), { ...defaultHandlers, 'chat.send': () => ({}) })
  fleet.pushChanges(Object.entries(RENAMED).map(([id, name]) => upsert('project', Number(id), {
    name, path: `/Users/dev/code/${name}`, host: null, isOpen: 1, createdAt: '2026-11-01 09:00:00.000', lastOpenedAt: '2026-11-25 09:00:00.000', settings: '{}',
  })))
  return { primary, fleet }
}

async function renderMachines(fleetURLs: string[] = []) {
  useApp.setState({ token: primary!.validToken, chatID: 3 })
  render(<App readSnapshot={readSnapshot} delays={[30, 60]}
    socketURL={(token, daemonID) => (daemonID ? (fleetURLs.push(daemonID), fleet!.url(token)) : primary!.url(token))} />)
  await waitFor(() => expect(useApp.getState().status).toBe('online'))
  await waitFor(() => expect(useApp.getState().sessions[FLEET_ID]?.status).toBe('online'))
}

async function openDrawer() {
  await userEvent.setup().click(screen.getByRole('button', { name: 'Open chats' }))
  return within(screen.getByRole('navigation', { name: 'Chats' }))
}

describe('fleet sessions', () => {
  it('lets paired devices call fleet.list', () => {
    expect(REMOTE_DEVICE_DENIED_COMMANDS).not.toContain(FLEET_LIST)
  })

  it('shows a refused fleet.list instead of silently opening no fleet sessions', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    primary = await FixtureServer.start(readFixture('mobile-v6.jsonl'), {
      ...defaultHandlers,
      'fleet.list': () => ({ error: { code: 'forbidden', message: 'Remote devices can’t run fleet.list.' } }),
    })
    useApp.setState({ token: primary.validToken, chatID: 3 })
    render(<App readSnapshot={readSnapshot} delays={[30, 60]} socketURL={(token) => primary!.url(token)} />)
    await waitFor(() => expect(useApp.getState().fleetError).toBe('Can’t list fleet machines: Remote devices can’t run fleet.list.'), { timeout: 3000 })
    expect(warn).toHaveBeenCalledWith('fleet.list failed', expect.anything())
    expect(Object.keys(useApp.getState().sessions)).toEqual([PRIMARY_ID])
    const drawer = await openDrawer()
    expect(within(drawer.getByRole('region', { name: 'Machines' })).getByRole('alert')).toHaveTextContent('Remote devices can’t run fleet.list.')
    warn.mockRestore()
  })

  it('builds the fleet socket URL', () => {
    const location = { protocol: 'https:', host: 'saturn.example' }
    expect(socketURL(location, 'a b')).toBe('wss://saturn.example/ws?token=a%20b')
    expect(socketURL(location, 'a b', FLEET_ID)).toBe(`wss://saturn.example/ws/fleet/${FLEET_ID}?token=a%20b`)
  })

  it('opens one session per other fleet machine found by fleet.list', async () => {
    await startMachines()
    const urls: string[] = []
    await renderMachines(urls)
    expect(urls).toEqual([FLEET_ID])
    expect(primary!.commands.map((command) => command.name)).toContain('fleet.list')
    expect(Object.keys(useApp.getState().sessions).sort()).toEqual([PRIMARY_ID, FLEET_ID].sort())
    expect(useApp.getState().sessions[FLEET_ID].name).toBe('macserver')
  })

  it('merges every machine’s projects into the sidebar, labelled with the machine', async () => {
    await startMachines()
    await renderMachines()
    const drawer = await openDrawer()
    const projects = within(drawer.getByRole('region', { name: 'Projects' }))
    await waitFor(() => expect(projects.getAllByRole('button', { name: /, (Local|SSH)/ })).toHaveLength(8))
    expect(projects.getByRole('button', { name: 'perigee, Local, 2 need you' })).toBeInTheDocument()
    expect(projects.getByRole('button', { name: 'apogee, SSH · macserver, 2 need you' })).toBeInTheDocument()
    expect(projects.getByRole('button', { name: /^relay, SSH · macserver/ })).toBeInTheDocument()
    expect(drawer.getByRole('button', { name: 'Needs you, 4 waiting' })).toBeInTheDocument()
    const machines = within(drawer.getByRole('region', { name: 'Machines' }))
    expect(machines.getByRole('button', { name: /^studio, / })).toBeInTheDocument()
    expect(machines.getByRole('group', { name: /^macserver, / })).toBeInTheDocument()
    expect(screen.getByRole('img', { name: '6 chats need you' })).toBeInTheDocument()
  })

  it('sends a fleet chat’s commands on that machine’s session', async () => {
    await startMachines()
    await renderMachines()
    const drawer = await openDrawer()
    const user = userEvent.setup()
    await user.click(drawer.getByRole('button', { name: 'Hamburger menu for mobile, Ready to merge, orbit' }))
    expect(useApp.getState().chatDaemonID).toBe(FLEET_ID)
    expect(await screen.findByText(/orbit · macserver/)).toBeInTheDocument()
    await user.type(screen.getByRole('textbox', { name: /message/i }), 'Ship it')
    await user.click(screen.getByRole('button', { name: 'Send' }))
    await waitFor(() => expect(fleet!.commands.find((command) => command.name === 'chat.send')?.args).toMatchObject({ chatID: 3, text: 'Ship it' }))
    expect(primary!.commands.some((command) => command.name === 'chat.send')).toBe(false)
    expect(fleet!.commands.some((command) => command.name === 'chat.markViewed')).toBe(true)

    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    await user.click(screen.getByRole('button', { name: 'Hamburger menu for mobile, Ready to merge, monorepo' }))
    expect(useApp.getState().chatDaemonID).toBeNull()
    await user.type(screen.getByRole('textbox', { name: /message/i }), 'Local one')
    await user.click(screen.getByRole('button', { name: 'Send' }))
    await waitFor(() => expect(primary!.commands.find((command) => command.name === 'chat.send')?.args).toMatchObject({ chatID: 3, text: 'Local one' }))
  })

  it('greys out an offline machine’s projects and keeps the others working', async () => {
    await startMachines()
    await renderMachines()
    fleet!.refusals.push(...Array(50).fill({ code: UNREACHABLE_CLOSE, reason: 'macserver is unreachable' }))
    fleet!.dropAll()
    await waitFor(() => expect(useApp.getState().sessions[FLEET_ID].statusDetail).toBe('macserver is unreachable'))
    const drawer = await openDrawer()
    const offline = drawer.getByRole('button', { name: /^apogee, macserver offline/ })
    expect(offline.closest('.project')).toHaveClass('offline')
    await userEvent.setup().click(drawer.getByRole('button', { name: 'Expand zenith' }))
    expect(within(drawer.getByRole('list', { name: 'zenith chats' })).getByRole('button', { name: 'Chat with Commander' })).toBeDisabled()
    expect(drawer.getByRole('group', { name: 'macserver, Offline, unhealthy, macserver is unreachable' })).toBeInTheDocument()
    expect(drawer.getByRole('button', { name: 'perigee, Local, 2 need you' })).toBeEnabled()
    expect(useApp.getState().status).toBe('online')
  })

  it('shows an unreachable machine that never connected as offline', async () => {
    await startMachines()
    fleet!.refusals.push(...Array(50).fill({ code: UNREACHABLE_CLOSE, reason: 'macserver is unreachable' }))
    useApp.setState({ token: primary!.validToken, chatID: 3 })
    render(<App readSnapshot={readSnapshot} delays={[30, 60]} socketURL={(token, daemonID) => (daemonID ? fleet!.url(token) : primary!.url(token))} />)
    await waitFor(() => expect(useApp.getState().sessions[FLEET_ID]?.statusDetail).toBe('macserver is unreachable'))
    const drawer = await openDrawer()
    expect(drawer.getByRole('status')).toHaveTextContent('macserver offline')
    expect(drawer.getAllByRole('button', { name: /, (Local|SSH)/ })).toHaveLength(4)
  })

  it('reconnects a fleet session on its own after it drops or is unreachable', async () => {
    await startMachines()
    await renderMachines()
    fleet!.refusals.push({ code: UNREACHABLE_CLOSE, reason: 'macserver is unreachable' }, { code: UNREACHABLE_CLOSE, reason: 'macserver is unreachable' })
    const before = fleet!.hellos.length
    fleet!.dropAll()
    await waitFor(() => expect(useApp.getState().sessions[FLEET_ID].status).toBe('offline'))
    await waitFor(() => expect(useApp.getState().sessions[FLEET_ID].status).toBe('online'))
    expect(fleet!.hellos.length).toBe(before + 1)
    expect(fleet!.hellos.at(-1)).toMatchObject({ daemonID: FLEET_ID })
    expect(useApp.getState().sessions[FLEET_ID].offlineSince).toBeNull()
  })

  it('shows plan alerts from every machine, labelled with the machine', async () => {
    await startMachines()
    await renderMachines()
    const base = { drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3, mcpReady: true, startedAt: '2026-11-25T09:00:00Z', agents: [] }
    const alert = { id: 'claude-session-25-1', provider: 'claude', window: 'session', threshold: 25, utilization: 27, at: '2026-12-10T19:12:00Z' }
    primary!.pushLive({ ...base, environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true }, planAlerts: [alert] })
    fleet!.pushLive({ ...base, environment: { hostName: 'macserver.local', homeDirectory: '/Users/dev', providerReady: true }, planAlerts: [alert] })
    await waitFor(() => expect(screen.getAllByText('Claude session limit at 25%')).toHaveLength(2))
    const toasts = within(screen.getByRole('region', { name: 'Plan limit alerts' })).getAllByRole('status').map((toast) => toast.textContent)
    expect(toasts.some((text) => text?.includes('studio · 27% used'))).toBe(true)
    expect(toasts.some((text) => text?.includes('macserver · 27% used'))).toBe(true)
  })

  it('drops a machine that fleet.list no longer reports', async () => {
    await startMachines()
    await renderMachines()
    primary!.handlers['fleet.list'] = () => []
    await useApp.getState().refreshFleet()
    expect(Object.keys(useApp.getState().sessions)).toEqual([PRIMARY_ID])
    await waitFor(() => expect(fleet!.clientCount).toBe(0))
  })
})

describe('mergeProjectSections', () => {
  it('labels fleet and offline projects', () => {
    const project = { id: 1, name: 'api', path: '', host: null, isOpen: true, runCommand: '', kind: 'project' as const }
    expect(projectSubtitle({ primary: true, machine: 'studio', offline: false, project })).toBe('Local')
    expect(projectSubtitle({ primary: true, machine: 'studio', offline: false, project: { ...project, host: 'box' } })).toBe('SSH · box')
    expect(projectSubtitle({ primary: false, machine: 'macserver', offline: false, project })).toBe('SSH · macserver')
    expect(projectSubtitle({ primary: false, machine: 'macserver', offline: true, project })).toBe('macserver offline')
    expect(projectSubtitle({ primary: true, machine: 'studio', offline: false, project: { ...project, host: '' } })).toBe('SSH')
    expect(projectSubtitle({ primary: true, machine: 'studio', offline: false, project: { ...project, host: '  ' } })).toBe('SSH')
    expect(projectSubtitle({ primary: false, machine: ' ', offline: false, project })).toBe('SSH')
  })

  it('interleaves machines by activity, with attention first', () => {
    const minutes = (value: number) => new Date(Date.UTC(2026, 11, 10, 9, value))
    const project = (id: number, name: string) => ({ id, name, path: `/code/${name}`, host: null, isOpen: true, runCommand: '', kind: 'project' as const })
    const summary = (daemonID: string, projectId: number, stage: string, value: number) => ({
      chat: { id: projectId, projectId, kind: 'task', closedAt: null }, project: project(projectId, ''), stage, lastActivity: minutes(value), daemonID,
    }) as unknown as ChatSummary
    const slice = (daemonID: string, primary: boolean, projects: ReturnType<typeof project>[]) => (
      { daemonID, machine: daemonID, primary, offline: false, records: { projects } as unknown as Records, open: [] }
    )
    const slices = [slice('local', true, [project(1, 'alpha'), project(2, 'gamma')]), slice('ssh', false, [project(1, 'beta'), project(2, 'delta')])]
    const chats = [summary('local', 1, 'idle', 10), summary('local', 2, 'building', 30), summary('ssh', 1, 'idle', 20), summary('ssh', 2, 'readyToMerge', 1)]
    const { projects } = mergeProjectSections(slices, chats, false)
    expect(projects.map((entry) => `${entry.daemonID}:${entry.project.name}`)).toEqual(['ssh:delta', 'local:gamma', 'ssh:beta', 'local:alpha'])
  })

  it('returns nothing extra for a primary with no fleet', () => {
    const state = useApp.getState()
    const slices = selectSlices(state)
    expect(slices).toHaveLength(1)
    expect(mergeProjectSections(slices, [], false)).toEqual({ projects: [], needsYouTotal: 0, offlineMachines: [] })
  })
})
