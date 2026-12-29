import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { gateFindings, workerChanged } from '../src/thread'
import { commands } from '../src/commands'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'
import { useApp } from '../src/store'

const TASK_90 = { projectId: 1, title: 'Crew task', body: '', status: 'running', kind: 'task', parentChatId: 3, createdAt: '2026-11-24 16:00:00.000', updatedAt: '2026-11-24 16:10:00.000' }
const TASK_70 = { projectId: 1, title: 'Tidy the footer', body: '', status: 'running', kind: 'task', parentChatId: 3, createdAt: '2026-11-25 14:59:00.000', updatedAt: '2026-11-25 15:05:00.000' }

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

const WORKERS = [
  { role: 'builder', name: 'Engine Dev', model: 'sonnet', leadRole: 'builder', leadModel: 'sonnet' },
  { role: 'qa-tester', name: 'QA', model: 'opus', leadRole: 'qa-tester', leadModel: 'sonnet' },
]

function specMessage(status: string, workers: unknown[] = WORKERS) {
  return upsert('chatMessage', 801, {
    projectId: 1, taskId: 90, kind: 'specDraft', title: 'Crew spec', status, createdAt: '2026-11-24 16:10:00.000',
    text: JSON.stringify({ criteria: 2, version: 1, draftId: 'draft-1', workers }),
  })
}

async function showSpec(status = 'open', workers: unknown[] = WORKERS) {
  server = await startFixture({ 'chat.updateSpecWorker': () => ({ criteria: 2, version: 1 }), 'chat.stopTask': () => ({ stoppedAt: '2026-11-24T16:12:00Z' }) })
  await renderApp(server)
  server.pushChanges([upsert('task', 90, TASK_90), specMessage(status, workers)])
  useApp.getState().openChat(90)
  return screen.findByRole('region', { name: /Spec Crew spec/ })
}

describe('parsing', () => {
  it('computes the changed dot only when a lead value is set', () => {
    expect(workerChanged({ role: 'builder', name: 'a', model: 'opus', leadModel: 'sonnet' })).toBe(true)
    expect(workerChanged({ role: 'checker', name: 'a', leadRole: 'builder' })).toBe(true)
    expect(workerChanged({ role: 'builder', name: 'a', model: 'sonnet', leadRole: 'builder', leadModel: 'sonnet' })).toBe(false)
    expect(workerChanged({ role: 'builder', name: 'a', model: 'opus' })).toBe(false)
  })

  it('reads finding metrics and falls back when they are missing', () => {
    const output = JSON.stringify({ gates: { findings: [
      { kind: 'size', severity: 'blocking', title: 'Large change', detail: 'big', value: 612, limit: 400, files: [{ path: 'a.swift', note: '+300' }, { path: '+2 more files' }] },
      { kind: 'duplication', severity: 'warning', title: 'Copy', detail: 'dup', file: 'b.swift', line: 12 },
    ] } })
    const [size, dup] = gateFindings(output)
    expect(size).toMatchObject({ value: 612, limit: 400 })
    expect(size.files).toEqual([{ path: 'a.swift', note: '+300' }, { path: '+2 more files', note: undefined }])
    expect(dup.value).toBeUndefined()
    expect(dup.files).toEqual([{ path: 'b.swift', note: ':12' }])
    expect(gateFindings('not json')).toEqual([])
    expect(gateFindings(null)).toEqual([])
  })
})

describe('commands', () => {
  it('sends the frozen shapes', async () => {
    const sent: Array<[string, unknown]> = []
    const api = commands({ send: async (name, args) => { sent.push([name, args]); return {} as never } })
    await api.updateSpecWorker({ chatID: 5, draftID: 'd', index: 1, role: 'reviewer', model: 'haiku' })
    await api.stopTask(5)
    expect(sent).toEqual([
      ['chat.updateSpecWorker', { chatID: 5, draftID: 'd', index: 1, role: 'reviewer', model: 'haiku' }],
      ['chat.stopTask', { chatID: 5 }],
    ])
  })
})

describe('spec card', () => {
  it('shows the waiting state, the changed dot and the change note', async () => {
    const spec = await showSpec()
    expect(spec).toHaveAttribute('data-state', 'waiting')
    expect(spec).toHaveClass('glow')
    expect(within(spec).getByText('Waiting for your approval')).toBeInTheDocument()
    expect(within(spec).getAllByRole('img', { name: 'Changed by you' })).toHaveLength(1)
    expect(within(spec).getByText('1 change from the Lead’s picks')).toBeInTheDocument()
    expect(within(spec).getByText(/About \$/)).toBeInTheDocument()
  })

  it('draws no changed dot for old payloads without lead picks', async () => {
    const spec = await showSpec('open', [{ role: 'builder', name: 'Engine Dev', model: 'opus' }])
    expect(within(spec).queryByRole('img', { name: 'Changed by you' })).not.toBeInTheDocument()
    expect(within(spec).getByText('These are the Lead’s picks')).toBeInTheDocument()
  })

  it('sends chat.updateSpecWorker from the model picker', async () => {
    const spec = await showSpec()
    const user = userEvent.setup()
    await user.click(within(spec).getByRole('button', { name: 'Model for Engine Dev' }))
    await user.click(within(spec).getByRole('button', { name: /Haiku/ }))
    await waitFor(() => expect(lastCommand('chat.updateSpecWorker')?.args).toEqual({ chatID: 90, draftID: 'draft-1', index: 0, model: 'haiku' }))
  })

  it('filters agents locally and sends the role from the agent picker', async () => {
    const spec = await showSpec()
    const user = userEvent.setup()
    await user.click(within(spec).getByRole('button', { name: 'Agent for Engine Dev' }))
    await user.type(within(spec).getByRole('searchbox', { name: 'Search agents' }), 'qa')
    const options = within(spec).getAllByRole('option')
    expect(options).toHaveLength(1)
    await user.click(within(options[0]).getByRole('button'))
    await waitFor(() => expect(lastCommand('chat.updateSpecWorker')?.args).toEqual({ chatID: 90, draftID: 'draft-1', index: 0, role: 'qa-tester' }))
  })

  it('sends chat.stopTask from Stop', async () => {
    const spec = await showSpec()
    await userEvent.setup().click(within(spec).getByRole('button', { name: 'Stop' }))
    await waitFor(() => expect(lastCommand('chat.stopTask')?.args).toEqual({ chatID: 90 }))
  })

  it('locks the crew once started', async () => {
    const spec = await showSpec('started')
    expect(spec).toHaveAttribute('data-state', 'started')
    expect(spec).not.toHaveClass('glow')
    expect(within(spec).getByText('Task started')).toBeInTheDocument()
    expect(within(spec).getByRole('button', { name: 'Model for Engine Dev' })).toBeDisabled()
    expect(within(spec).queryByRole('button', { name: 'Stop' })).not.toBeInTheDocument()
  })

  it('shows the stopped state while the chat has stoppedAt', async () => {
    const spec = await showSpec()
    server!.pushChanges([upsert('task', 90, { ...TASK_90, stoppedAt: '2026-11-24T16:12:00Z' })])
    await waitFor(() => expect(screen.getByRole('region', { name: /Spec Crew spec/ })).toHaveAttribute('data-state', 'stopped'))
    const stopped = screen.getByRole('region', { name: /Spec Crew spec/ })
    expect(within(stopped).getByText('Stopped · waiting for your message')).toBeInTheDocument()
    expect(within(stopped).queryByRole('button', { name: 'Approve & start' })).not.toBeInTheDocument()
    expect(spec).toBeDefined()
  })
})

describe('gate card', () => {
  const FINDINGS = JSON.stringify({ gates: { findings: [
    { kind: 'size', severity: 'blocking', title: 'Change is large', detail: 'Over the size limit', value: 612, limit: 400, files: [{ path: 'Engine.swift', note: '+300' }, { path: '+3 more files' }] },
    { kind: 'complexity', severity: 'warning', title: 'Complex function', detail: 'Branchy', value: 14, limit: 10, files: [{ path: 'Run.swift', note: ':88' }] },
  ] } })

  async function showGate(status = 'open') {
    server = await startFixture({ 'run.resolveGates': () => ({}) })
    await renderApp(server)
    server.pushChanges([
      upsert('task', 70, TASK_70),
      upsert('run', 77, { projectId: 1, taskId: 70, workflow: 'delivery', currentStep: 'gates', status: 'running', startedAt: '2026-11-25 15:00:00.000', title: 'Tidy', workflowSnapshot: '', engineState: '{}', baseBranch: 'main', costUSD: 0 }),
      upsert('runStep', 901, { runId: 77, stepId: 'gates', iteration: 1, status: 'done', outcome: 'passed', output: FINDINGS, costUSD: 0, startedAt: '2026-11-25 15:05:00.000' }),
      upsert('chatRequest', 951, { projectId: 1, taskId: 70, runId: 77, kind: 'gate', title: 'Gate findings', body: 'Two things need a look.', status, createdAt: '2026-11-25 15:05:01.000', resolvedAt: status === 'open' ? null : '2026-11-25 15:08:00.000' }),
    ])
    useApp.getState().openChat(70)
    return screen.findByRole('region', { name: 'Approval' })
  }

  it('starts folded and opens the details with value bars and file chips', async () => {
    const gate = await showGate()
    expect(gate).toHaveAttribute('data-state', 'folded')
    expect(gate).toHaveClass('glow')
    const toggle = within(gate).getByRole('button', { name: /Details/ })
    expect(toggle).toHaveTextContent('2 findings · 1 decision, 1 warning')
    await userEvent.setup().click(toggle)
    expect(gate).toHaveAttribute('data-state', 'open')
    expect(within(gate).getByText('612 / limit 400')).toBeInTheDocument()
    expect(within(gate).getByText('14 / limit 10')).toBeInTheDocument()
    expect(within(gate).getByText('Engine.swift')).toBeInTheDocument()
    expect(within(gate).getByText(':88')).toBeInTheDocument()
    expect(within(gate).getByText('+3 more files')).toBeInTheDocument()
  })

  it('sends resolveGates proceed true for Allow and continue', async () => {
    const gate = await showGate()
    const user = userEvent.setup()
    await user.click(within(gate).getByRole('button', { name: 'Allow and continue' }))
    await waitFor(() => expect(lastCommand('run.resolveGates')?.args).toEqual({ runID: 77, proceed: true, requestID: 951 }))
  })

  it('sends resolveGates proceed false for the alternative', async () => {
    const gate = await showGate()
    await userEvent.setup().click(within(gate).getByRole('button', { name: 'Ask for an alternative' }))
    await waitFor(() => expect(lastCommand('run.resolveGates')?.args).toEqual({ runID: 77, proceed: false, requestID: 951 }))
  })

  it('sends chat.stopTask from Stop and shows the stopped state', async () => {
    const gate = await showGate()
    server!.commands.length = 0
    await userEvent.setup().click(within(gate).getByRole('button', { name: 'Stop' }))
    await waitFor(() => expect(lastCommand('chat.stopTask')?.args).toEqual({ chatID: 70 }))
    server!.pushChanges([upsert('task', 70, { ...TASK_70, stoppedAt: '2026-11-25T15:09:00Z' })])
    await waitFor(() => expect(screen.getByRole('region', { name: 'Approval' })).toHaveAttribute('data-state', 'stopped'))
    expect(within(screen.getByRole('region', { name: 'Approval' })).getByText('Stopped · waiting for your message')).toBeInTheDocument()
  })

  it('shows the allowed state once resolved', async () => {
    const gate = await showGate('answered')
    expect(gate).toHaveAttribute('data-state', 'allowed')
    expect(gate).not.toHaveClass('glow')
    expect(within(gate).getByText(/Allowed by you/)).toBeInTheDocument()
    expect(within(gate).queryByRole('button', { name: 'Allow and continue' })).not.toBeInTheDocument()
  })
})
