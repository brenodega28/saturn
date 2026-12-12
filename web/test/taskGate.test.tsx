import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { useApp } from '../src/store'
import { taskGateState, taskReportGate } from '../src/thread'
import type { Run, RunStep } from '../src/records'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const HOLD = JSON.stringify({ hold: { reason: 'gates', stepId: 'gates', runStepId: 900, requestId: 950, message: 'Gates found blocking issues', handledBy: 'user' } })

function run(status: string, extra: Record<string, unknown> = {}) {
  return upsert('run', 77, {
    projectId: 1, taskId: 70, workflow: 'delivery', currentStep: 'gates', status, startedAt: '2026-11-25 15:00:00.000', title: 'Tidy the footer',
    workflowSnapshot: '', engineState: status === 'waitingOnYou' ? HOLD : '{}', baseBranch: 'main', costUSD: 0, ...extra,
  })
}

function gateStep(status: string, outcome: string | null) {
  return upsert('runStep', 900, {
    runId: 77, stepId: 'gates', iteration: 1, status, outcome, costUSD: 0, startedAt: '2026-11-25 15:05:00.000', endedAt: outcome ? '2026-11-25 15:06:00.000' : null,
  })
}

async function showLiveCard(handlers = {}) {
  server = await startFixture(handlers)
  await renderApp(server)
  server.pushChanges([
    upsert('task', 70, { projectId: 1, title: 'Tidy the footer', body: '', status: 'running', kind: 'task', parentChatId: 3, createdAt: '2026-11-25 14:59:00.000', updatedAt: '2026-11-25 15:05:00.000' }),
    run('waitingOnYou'),
    gateStep('waitingOnYou', null),
    upsert('chatRequest', 950, { projectId: 1, taskId: 70, runId: 77, kind: 'gate', title: 'Gate findings', body: 'Unused import in footer.tsx', status: 'open', createdAt: '2026-11-25 15:05:00.000' }),
    upsert('chatMessage', 940, {
      projectId: 1, taskId: 3, kind: 'note', text: 'Task “Tidy the footer” needs your decision on gate findings — saturn://chat/70', title: 'task-report:70:gate-decision:77:900',
      createdAt: '2026-11-25 15:05:01.000',
    }),
  ])
  return await screen.findByRole('region', { name: 'Gates for Tidy the footer' })
}

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

describe('Task gate card in the Commander chat', () => {
  it('parses only gate-decision notes that carry a run and step', () => {
    expect(taskReportGate('task-report:70:gate-decision:77:900')).toEqual({ taskId: 70, runId: 77, stepId: 900 })
    expect(taskReportGate('task-report:70:gate-decision')).toBeNull()
    expect(taskReportGate('task-report:70:ready-to-merge:77:900')).toBeNull()
    expect(taskReportGate(null)).toBeNull()
  })

  it('derives the gate state from the run and its step', () => {
    const holding = { id: 77, status: 'waitingOnYou', engineState: HOLD } as unknown as Run
    const steps = (outcome: string | null, status = 'succeeded') => [{ id: 900, runId: 77, stepId: 'gates', status, outcome }] as unknown as RunStep[]
    expect(taskGateState(holding, steps(null, 'waitingOnYou'), 900)).toBe('waiting')
    const moved = { ...holding, status: 'running', engineState: '{}', currentStep: 'build' } as Run
    expect(taskGateState(moved, steps('changes_requested'), 900)).toBe('sentBack')
    expect(taskGateState(moved, steps('passed'), 900)).toBe('accepted')
    const stopped = { ...holding, status: 'cancelled', engineState: '{}' } as Run
    expect(taskGateState(stopped, steps(null, 'waitingOnYou'), 900)).toBe('accepted')
    expect(taskGateState(stopped, steps('changes_requested'), 900)).toBe('sentBack')
  })

  it('shows the live card below the note and continues with proceed true', async () => {
    const card = await showLiveCard({ 'run.resolveGates': () => ({}) })
    const note = screen.getByText(/needs your decision on gate findings/)
    expect(note.compareDocumentPosition(card) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy()
    expect(within(card).getByText('Unused import in footer.tsx')).toBeInTheDocument()
    expect(card).toHaveClass('bg-need')
    expect(card).not.toHaveClass('bg-stuck')
    await userEvent.setup().click(within(card).getByRole('button', { name: 'Allow and continue' }))
    await waitFor(() => expect(lastCommand('run.resolveGates')?.args).toEqual({ runID: 77, proceed: true, requestID: 950 }))
  })

  it('sends the work back with proceed false', async () => {
    const card = await showLiveCard({ 'run.resolveGates': () => ({}) })
    await userEvent.setup().click(within(card).getByRole('button', { name: 'Ask for an alternative' }))
    await waitFor(() => expect(lastCommand('run.resolveGates')?.args).toEqual({ runID: 77, proceed: false, requestID: 950 }))
  })

  it('collapses into an outcome row with Open task', async () => {
    await showLiveCard()
    server!.pushChanges([gateStep('succeeded', 'passed'), run('running', { currentStep: 'end' })])
    const row = await screen.findByRole('region', { name: 'Gates for Tidy the footer' })
    await waitFor(() => expect(row).toHaveTextContent('Accepted'))
    expect(within(row).queryByRole('button', { name: 'Allow and continue' })).not.toBeInTheDocument()
    await userEvent.setup().click(within(row).getByRole('button', { name: 'Open task' }))
    expect(useApp.getState().chatID).toBe(70)
  })

  it('shows Sent back once the step routes to the builders', async () => {
    await showLiveCard()
    server!.pushChanges([gateStep('succeeded', 'changes_requested'), run('running', { currentStep: 'build' })])
    await waitFor(() => expect(screen.getByRole('region', { name: 'Gates for Tidy the footer' })).toHaveTextContent('Sent back'))
  })
})
