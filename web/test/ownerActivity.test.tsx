import { screen, waitFor, within } from '@testing-library/react'
import { afterEach, describe, expect, it } from 'vitest'
import { chatOwner } from '../src/chats'
import { decodeActivityLine } from '../src/protocol'
import type { TaskActivityLineWire } from '../src/protocol'
import { selectRecords, useApp } from '../src/store'
import { ownerActivityRunning } from '../src/thread'
import type { FixtureServer } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

function wireLine(agentId: number, isRunning: boolean): TaskActivityLineWire {
  return {
    id: `activity-${agentId}`, agentId, agentName: 'Pilot', role: 'pilot',
    startedAt: '2026-11-25T13:40:30Z', updatedAt: '2026-11-25T13:41:00Z', isRunning, failureCount: 0,
    actions: [{ kind: 'ranCommands', key: 'ranCommands', label: 'Ran 1 command', count: 1 }],
    tools: [{ id: 't1', name: 'Bash', target: 'git log --oneline', isError: false, isFinished: !isRunning, actionKeys: ['ranCommands'] }],
  }
}

const line = (agentId: number, isRunning: boolean) => decodeActivityLine(wireLine(agentId, isRunning))

describe('ownerActivityRunning', () => {
  it('is true only for a running line of the owner', () => {
    expect(ownerActivityRunning([line(1, true)], 1)).toBe(true)
    expect(ownerActivityRunning([line(2, false), line(1, true)], 1)).toBe(true)
  })

  it('is false for another agent, a finished line, no lines or no owner', () => {
    expect(ownerActivityRunning([line(2, true)], 1)).toBe(false)
    expect(ownerActivityRunning([line(1, false)], 1)).toBe(false)
    expect(ownerActivityRunning([], 1)).toBe(false)
    expect(ownerActivityRunning(undefined, 1)).toBe(false)
    expect(ownerActivityRunning([line(1, true)], undefined)).toBe(false)
  })
})

describe('Chat owner typing row', () => {
  async function openPilotChat(state: { isRunning: boolean; isQueued: boolean }) {
    server = await startFixture({ 'chat.activity': () => [] })
    await renderApp(server)
    const owner = chatOwner(selectRecords(useApp.getState()), 3)!
    server.pushLive({
      drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3,
      environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true },
      agents: [owner.id, { canResume: false, isUpdatingMemory: false, setupFailed: false, isSettingUp: false, isStopping: false, queuedMessages: [], ...state }],
    })
    const log = screen.getByRole('log', { name: 'Chat with the Pilot' })
    return { owner, log }
  }

  it('shows the row while the owner runs with no activity line', async () => {
    const { log } = await openPilotChat({ isRunning: true, isQueued: false })
    await waitFor(() => expect(within(log).getByRole('status')).toHaveTextContent('Pilot is thinking'))
  })

  it('hides the row while the owner has a running activity line', async () => {
    const { owner, log } = await openPilotChat({ isRunning: true, isQueued: false })
    await within(log).findByRole('status')
    server!.pushEvent({ taskActivity: { taskId: 3, lines: [wireLine(owner.id, true)] } })
    await within(log).findByRole('region', { name: 'Pilot activity' })
    expect(within(log).queryByRole('status')).not.toBeInTheDocument()
  })

  it('keeps the row for another agent’s running line and for a finished owner line', async () => {
    const { owner, log } = await openPilotChat({ isRunning: true, isQueued: false })
    server!.pushEvent({ taskActivity: { taskId: 3, lines: [wireLine(owner.id + 100, true), wireLine(owner.id, false)] } })
    await within(log).findAllByRole('region', { name: 'Pilot activity' })
    expect(within(log).getByRole('status')).toHaveTextContent('Pilot is thinking')
  })

  it('keeps a pushed activity line when an older chat.activity reply arrives after it', async () => {
    let answered = false
    server = await startFixture({
      'chat.activity': (_args, fixture) => {
        fixture.pushEvent({ taskActivity: { taskId: 3, lines: [wireLine(1, true)] } })
        answered = true
        return []
      },
    })
    await renderApp(server)
    await waitFor(() => expect(answered).toBe(true))
    await new Promise((resolve) => setTimeout(resolve, 100))
    expect(screen.getByRole('region', { name: 'Pilot activity' })).toBeInTheDocument()
  })

  it('keeps the queued row', async () => {
    const { log } = await openPilotChat({ isRunning: false, isQueued: true })
    await waitFor(() => expect(within(log).getByRole('status')).toHaveTextContent('Pilot is queued'))
  })
})
