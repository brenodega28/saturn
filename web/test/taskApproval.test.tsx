import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { useApp } from '../src/store'
import { finishProgressLabel, shownFinishProgress, taskReportApproval } from '../src/thread'
import type { Run } from '../src/records'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const WORKFLOW = 'name: Small task\nsteps:\n  - id: build\n    type: agent\n    agent: builder\n  - id: approve\n    type: approval\n'
const HOLD = JSON.stringify({ hold: { reason: 'approval', stepId: 'approve', runStepId: 900, requestId: 950, message: 'You approve', handledBy: 'user' } })

function run(status: string, extra: Record<string, unknown> = {}) {
  return upsert('run', 77, {
    projectId: 1, taskId: 70, workflow: 'small-task', currentStep: 'approve', status, startedAt: '2026-11-25 15:00:00.000', title: 'Tidy the footer',
    workflowSnapshot: WORKFLOW, engineState: status === 'waitingOnYou' ? HOLD : '{}', baseBranch: 'main', costUSD: 0, ...extra,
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
    upsert('chatMessage', 940, {
      projectId: 1, taskId: 3, kind: 'note', text: 'Task “Tidy the footer” is ready to merge — saturn://chat/70', title: 'task-report:70:ready-to-merge:77:900',
      createdAt: '2026-11-25 15:05:01.000',
    }),
  ])
  return await screen.findByRole('region', { name: 'Approval for Tidy the footer' })
}

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

describe('Task approval card in the Commander chat', () => {
  it('parses only ready-to-merge notes that carry a run and step', () => {
    expect(taskReportApproval('task-report:70:ready-to-merge:77:900')).toEqual({ taskId: 70, runId: 77, stepId: 900 })
    expect(taskReportApproval('task-report:70:ready-to-merge')).toBeNull()
    expect(taskReportApproval('task-report:70:finished')).toBeNull()
    expect(taskReportApproval(null)).toBeNull()
  })

  it('shows the live card below the note and approves through run.resolveApproval', async () => {
    const card = await showWaitingCard({ 'run.resolveApproval': () => ({}) })
    const note = screen.getByText(/Tidy the footer” is ready to merge/)
    expect(note.compareDocumentPosition(card) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy()
    expect(within(card).getByText('You approve')).toBeInTheDocument()
    expect(within(card).getByText('Merge the footer tidy-up?')).toBeInTheDocument()
    await userEvent.setup().click(within(card).getByRole('button', { name: 'Approve & merge into main' }))
    await waitFor(() => expect(lastCommand('run.resolveApproval')?.args).toEqual({ runID: 77, approved: true, requestID: 950 }))
  })

  it('requests changes with a note', async () => {
    const card = await showWaitingCard({ 'run.resolveApproval': () => ({}) })
    const user = userEvent.setup()
    await user.click(within(card).getByRole('button', { name: 'Request changes' }))
    await user.type(within(card).getByRole('textbox', { name: 'What should change?' }), 'Keep the old links')
    await user.click(within(card).getByRole('button', { name: 'Request changes' }))
    await waitFor(() => expect(lastCommand('run.resolveApproval')?.args).toEqual({ runID: 77, approved: false, note: 'Keep the old links', requestID: 950 }))
  })

  it('uses the ready tone, not the need tone, on the Commander approval card', async () => {
    const card = await showWaitingCard()
    expect(card).toHaveClass('bg-ready')
    expect(card).not.toHaveClass('bg-need')
    expect(within(card).getByText('Ready to merge')).toHaveClass('pill', 'bg-ready', 'tone-ready')
  })

  it('uses the ready tone on the task chat approval card and keeps Needs you for gates', async () => {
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
    expect(gate).toHaveClass('bg-need')
    expect(within(gate).getByText('Needs you')).toBeInTheDocument()
  })

  it('opens the task chat from its link', async () => {
    const card = await showWaitingCard()
    await userEvent.setup().click(within(card).getByRole('button', { name: 'Open task' }))
    expect(useApp.getState().chatID).toBe(70)
  })

  it('shows Preparing the delivery branch right after Approve', async () => {
    const card = await showWaitingCard({ 'run.resolveApproval': () => ({}) })
    await userEvent.setup().click(within(card).getByRole('button', { name: 'Approve & merge into main' }))
    await waitFor(() => expect(within(card).getByRole('status')).toHaveTextContent('Preparing the delivery branch…'))
    expect(within(card).queryByRole('button', { name: /Approve/ })).not.toBeInTheDocument()
  })

  it('follows the live finish progress until the run is queued', async () => {
    await showWaitingCard()
    const base = { drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3, mcpReady: true, startedAt: '2026-11-25T09:00:00Z', environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true }, agents: [] }
    server!.pushChanges([approvalStep('succeeded', 'approved'), run('running', { currentStep: 'end' })])
    server!.pushLive({ ...base, finishProgress: [{ runId: 77, phase: 'queueing' }] })
    const card = await screen.findByRole('region', { name: 'Approval for Tidy the footer' })
    await waitFor(() => expect(card).toHaveTextContent('Approved · Adding to the merge queue…'))
    server!.pushChanges([run('queuedToMerge', { currentStep: 'end' })])
    server!.pushLive({ ...base, mergeQueue: [{ id: 1, projectId: 1, taskId: 70, runId: 77, title: 'Tidy the footer', state: 'queued', position: 2, conflictFiles: [] }] })
    await waitFor(() => expect(card).toHaveTextContent('Approved · Queued to merge (#2)'))
  })

  it('shows Approved · merged once the run finishes', async () => {
    await showWaitingCard()
    server!.pushChanges([approvalStep('succeeded', 'approved'), run('succeeded', { currentStep: 'end', endedAt: '2026-11-25 15:07:00.000', mergedAt: '2026-11-25 15:07:00.000' })])
    const card = await screen.findByRole('region', { name: 'Approval for Tidy the footer' })
    await waitFor(() => expect(card).toHaveTextContent('Approved · merged'))
    expect(within(card).queryByRole('button', { name: /Approve/ })).not.toBeInTheDocument()
  })

  it('shows the merge failure with its error', async () => {
    await showWaitingCard()
    server!.pushChanges([
      approvalStep('succeeded', 'approved'),
      upsert('runStep', 901, { runId: 77, stepId: 'end', iteration: 1, status: 'failed', output: JSON.stringify({ summary: 'Merge conflict in footer.css' }), costUSD: 0, startedAt: '2026-11-25 15:06:30.000' }),
      run('waitingOnYou', { currentStep: 'end', engineState: '{}', lastError: 'Merge conflict in footer.css' }),
    ])
    const card = await screen.findByRole('region', { name: 'Approval for Tidy the footer' })
    await waitFor(() => expect(card).toHaveTextContent('Merge failed: Merge conflict in footer.css'))
  })

  it('shows Changes requested once the step is sent back', async () => {
    await showWaitingCard()
    server!.pushChanges([approvalStep('succeeded', 'changes_requested'), run('running', { currentStep: 'build' })])
    const card = await screen.findByRole('region', { name: 'Approval for Tidy the footer' })
    await waitFor(() => expect(card).toHaveTextContent('Changes requested'))
  })

  it('keeps an old ready-to-merge note plain', async () => {
    server = await startFixture()
    await renderApp(server)
    server.pushChanges([upsert('chatMessage', 941, {
      projectId: 1, taskId: 3, kind: 'note', text: 'Task “Old” is ready to merge — saturn://chat/71', title: 'task-report:71:ready-to-merge', createdAt: '2026-11-25 15:05:01.000',
    })])
    expect(await screen.findByText(/Task “Old” is ready to merge/)).toBeInTheDocument()
    expect(screen.queryByRole('region', { name: /^Approval for/ })).not.toBeInTheDocument()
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

    it('shows the error with Approve to retry and Request changes', async () => {
      await failFinish()
      const card = await screen.findByRole('region', { name: 'Approval for Tidy the footer' })
      await waitFor(() => expect(within(card).getByRole('status')).toHaveTextContent('Merge conflict in footer.css'))
      expect(card).toHaveTextContent('Couldn’t merge')
      expect(card).toHaveClass('bg-stuck')
      const user = userEvent.setup()
      await user.click(within(card).getByRole('button', { name: 'Approve & merge into main' }))
      await waitFor(() => expect(lastCommand('run.resolveApproval')?.args).toMatchObject({ runID: 77, approved: true }))
      await waitFor(() => expect(within(card).getByRole('status')).toHaveTextContent('Preparing the delivery branch…'))
    })

    it('sends the work back with a note', async () => {
      await failFinish()
      const card = await screen.findByRole('region', { name: 'Approval for Tidy the footer' })
      const user = userEvent.setup()
      await user.click(await within(card).findByRole('button', { name: 'Request changes' }))
      await user.type(within(card).getByRole('textbox', { name: 'What should change?' }), 'Rebase on main')
      await user.click(within(card).getByRole('button', { name: 'Request changes' }))
      await waitFor(() => expect(lastCommand('run.resolveApproval')?.args).toMatchObject({ runID: 77, approved: false, note: 'Rebase on main' }))
      server!.pushChanges([run('running', { currentStep: 'build', engineState: '{}' })])
      await waitFor(() => expect(screen.getByRole('region', { name: 'Approval for Tidy the footer' })).toHaveTextContent('Changes requested'))
    })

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
