import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { useApp } from '../src/store'
import { finishProgressLabel, shownFinishProgress } from '../src/thread'
import type { Run } from '../src/records'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const HOLD = JSON.stringify({ hold: { reason: 'approval', stepId: 'approve', runStepId: 900, requestId: 950, message: 'You approve', handledBy: 'user' } })

function run(status: string, extra: Record<string, unknown> = {}) {
  return upsert('run', 77, {
    projectId: 1, taskId: 70, workflow: 'delivery', currentStep: 'approve', status, startedAt: '2026-11-25 15:00:00.000', title: 'Tidy the footer',
    workflowSnapshot: '', engineState: status === 'waitingOnYou' ? HOLD : '{}', baseBranch: 'main', costUSD: 0, ...extra,
  })
}

function approvalStep(status: string, outcome: string | null) {
  return upsert('runStep', 900, {
    runId: 77, stepId: 'approve', iteration: 1, status, outcome, costUSD: 0, startedAt: '2026-11-25 15:05:00.000', endedAt: outcome ? '2026-11-25 15:06:00.000' : null,
  })
}

async function showWaitingCard(handlers = {}) {
  server = await startFixture(handlers)
  await renderApp(server)
  server.pushChanges([
    upsert('task', 70, { projectId: 1, title: 'Tidy the footer', body: '', status: 'running', kind: 'task', parentChatId: 3, createdAt: '2026-11-25 14:59:00.000', updatedAt: '2026-11-25 15:05:00.000' }),
    run('waitingOnYou'),
    approvalStep('waitingOnYou', null),
    upsert('chatRequest', 950, { projectId: 1, taskId: 70, runId: 77, kind: 'approval', title: 'You approve', body: 'Merge the footer tidy-up?', status: 'open', createdAt: '2026-11-25 15:05:00.000' }),
  ])
}

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

describe('Approval card', () => {
  it('uses the ready tone on the task chat approval card and glows the gate card', async () => {
    server = await startFixture()
    await renderApp(server)
    server.pushChanges([
      upsert('task', 70, { projectId: 1, title: 'Tidy the footer', body: '', status: 'running', kind: 'task', parentChatId: 3, createdAt: '2026-11-25 14:59:00.000', updatedAt: '2026-11-25 15:05:00.000' }),
      run('running', { currentStep: 'build' }),
      upsert('chatRequest', 950, { projectId: 1, taskId: 70, runId: 77, kind: 'approval', title: 'You approve', body: '', status: 'open', createdAt: '2026-11-25 15:05:00.000' }),
      upsert('chatRequest', 951, { projectId: 1, taskId: 70, runId: 77, kind: 'gate', title: 'Gate', body: '', status: 'open', createdAt: '2026-11-25 15:05:01.000' }),
    ])
    useApp.getState().openChat(70)
    const [approval, gate] = await screen.findAllByRole('region', { name: 'Approval' })
    expect(approval).toHaveClass('bg-ready')
    expect(within(approval).getByText('Ready to merge')).toHaveClass('pill', 'bg-ready', 'tone-ready')
    expect(within(approval).queryByText('Needs you')).not.toBeInTheDocument()
    expect(gate).toHaveClass('glow')
    expect(within(gate).getByText('Needs your decision')).toBeInTheDocument()
  })

  it('derives finish progress from the run, its hold and the live state', () => {
    const base = { id: 77, status: 'running', currentStep: 'end', lastError: null } as unknown as Run
    const empty = { finishProgress: [], mergeQueue: [] }
    expect(shownFinishProgress(base, null, empty)).toEqual({ runId: 77, phase: 'preparingDelivery' })
    expect(shownFinishProgress({ ...base, currentStep: 'build' }, null, empty)).toBeNull()
    expect(shownFinishProgress({ ...base, status: 'queuedToMerge' }, null, { finishProgress: [{ runId: 77, phase: 'queued', position: 3 }], mergeQueue: [] })?.position).toBe(3)
    const failed = shownFinishProgress(base, { reason: 'step_failed', stepId: 'end', message: 'Step failed' }, { finishProgress: [{ runId: 77, phase: 'failed', error: 'Merge conflict' }], mergeQueue: [] })
    expect(failed && finishProgressLabel(failed)).toBe('Merge conflict')
    expect(shownFinishProgress(base, { reason: 'approval', stepId: 'approve', message: 'You approve' }, empty)).toBeNull()
  })

  describe('after a failed Finish', () => {
    const FAILED = JSON.stringify({ hold: { reason: 'step_failed', stepId: 'end', message: 'End failed', handledBy: 'user' } })

    async function failFinish() {
      await showWaitingCard({ 'run.resolveApproval': () => ({}) })
      server!.pushChanges([
        approvalStep('succeeded', 'approved'),
        upsert('chatRequest', 950, { projectId: 1, taskId: 70, runId: 77, kind: 'approval', title: 'You approve', body: 'Merge the footer tidy-up?', status: 'answered', response: 'approved', createdAt: '2026-11-25 15:05:00.000' }),
        run('waitingOnYou', { currentStep: 'end', engineState: FAILED, lastError: 'Merge conflict in footer.css' }),
      ])
    }

    it('brings the buttons back on the task chat approval card', async () => {
      await failFinish()
      useApp.getState().openChat(70)
      const card = await screen.findByRole('region', { name: 'Approval' })
      await waitFor(() => expect(within(card).getByRole('status')).toHaveTextContent('Merge conflict in footer.css'))
      expect(card).toHaveClass('bg-stuck')
      await userEvent.setup().click(within(card).getByRole('button', { name: 'Approve' }))
      await waitFor(() => expect(lastCommand('run.resolveApproval')?.args).toMatchObject({ runID: 77, approved: true }))
      await waitFor(() => expect(within(card).queryByRole('button', { name: 'Approve' })).not.toBeInTheDocument())
    })
  })
})
