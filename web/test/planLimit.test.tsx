import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { decodeLive, emptyLive } from '../src/protocol'
import { guardPercent, guardResetLabel, guardWindowTitle, providerForModel, providersOf } from '../src/providers'
import { useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const GUARD = { provider: 'claude' as const, window: 'week', utilization: 0.91, resetsAt: '2026-12-14T09:00:00Z' }
const HOLD = JSON.stringify({ hold: { reason: 'plan_limit', stepId: 'build', requestId: 960, message: 'Paused', planLimit: GUARD, handledBy: 'user' } })

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

async function showPausedTask(handlers = {}) {
  server = await startFixture(handlers)
  await renderApp(server)
  server.pushChanges([
    upsert('task', 80, { projectId: 1, title: 'Migrate settings', body: '', status: 'running', kind: 'task', parentChatId: 3, createdAt: '2026-11-25 14:59:00.000', updatedAt: '2026-11-25 15:05:00.000' }),
    upsert('run', 88, { projectId: 1, taskId: 80, workflow: 'delivery', currentStep: 'build', status: 'waitingOnYou', startedAt: '2026-11-25 15:00:00.000', title: 'Migrate settings', workflowSnapshot: '', engineState: HOLD, baseBranch: 'main', costUSD: 0 }),
    upsert('agent', 90, { projectId: 1, runId: 88, role: 'builder', name: 'Dev A', status: 'idle', model: 'sonnet', createdAt: '2026-11-25 15:00:00.000', updatedAt: '2026-11-25 15:01:00.000' }),
    upsert('agent', 91, { projectId: 1, runId: 88, role: 'builder', name: 'Dev B', status: 'idle', model: 'agy:gemini-3-pro', createdAt: '2026-11-25 15:00:00.000', updatedAt: '2026-11-25 15:01:00.000' }),
    upsert('chatRequest', 960, { projectId: 1, taskId: 80, runId: 88, kind: 'plan_limit', title: 'Plan limit reached', body: '', status: 'open', createdAt: '2026-11-25 15:05:00.000' }),
  ])
  useApp.getState().openChat(80)
}

describe('providers', () => {
  it('maps models to providers without repeats', () => {
    expect(providerForModel('agy:gemini-3-pro')).toBe('antigravity')
    expect(providerForModel('opus')).toBe('claude')
    expect(providersOf(['opus', 'agy:x', 'sonnet'])).toEqual(['claude', 'antigravity'])
  })

  it('describes a guard', () => {
    expect(guardPercent(GUARD)).toBe(91)
    expect(guardWindowTitle(GUARD)).toBe('weekly')
    expect(guardResetLabel(GUARD)).toBeTruthy()
  })
})

describe('plan limit protocol', () => {
  it('decodes live guards and defaults to none', () => {
    expect(emptyLive().planLimitGuards).toEqual([])
    expect(decodeLive({ planLimitGuards: [GUARD] } as never).planLimitGuards).toEqual([GUARD])
    expect(decodeLive({} as never).planLimitGuards).toEqual([])
  })
})

describe('Paused plan limit', () => {
  it('shows provider, window, percent and reset time', async () => {
    await showPausedTask()
    const card = await screen.findByRole('region', { name: 'Plan limit' })
    expect(within(card).getByText('Claude')).toBeInTheDocument()
    expect(within(card).getByText('weekly')).toBeInTheDocument()
    expect(within(card).getByText('91%')).toBeInTheDocument()
    expect(within(card).getByText('Resets')).toBeInTheDocument()
  })

  it('resumes anyway with run.resolveHold continue', async () => {
    await showPausedTask({ 'run.resolveHold': () => ({}) })
    const card = await screen.findByRole('region', { name: 'Plan limit' })
    await userEvent.setup().click(within(card).getByRole('button', { name: 'Resume anyway' }))
    await waitFor(() => expect(lastCommand('run.resolveHold')?.args).toMatchObject({ runId: 88, action: 'continue' }))
  })

  it('fails the run with run.resolveHold fail', async () => {
    await showPausedTask({ 'run.resolveHold': () => ({}) })
    const card = await screen.findByRole('region', { name: 'Plan limit' })
    await userEvent.setup().click(within(card).getByRole('button', { name: 'Fail' }))
    await waitFor(() => expect(lastCommand('run.resolveHold')?.args).toMatchObject({ runId: 88, action: 'fail' }))
  })

  it('shows both provider badges on the task row', async () => {
    await showPausedTask()
    await screen.findByRole('region', { name: 'Plan limit' })
    await userEvent.setup().click(screen.getByRole('button', { name: 'Open chats' }))
    const row = await screen.findByRole('button', { name: /^Migrate settings,/ })
    expect(row.querySelectorAll('.provider-badge')).toHaveLength(2)
  })
})
