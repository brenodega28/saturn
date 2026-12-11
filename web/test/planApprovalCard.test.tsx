import { act, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { commands } from '../src/commands'
import type { Plan } from '../src/protocol'
import { useApp } from '../src/store'
import { crewChoices, heldPlan, planModels, planWorkers, withModels } from '../src/thread'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const PLAN: Plan = {
  summary: 'Split the footer work in two.',
  tasks: [
    { id: 'engine', title: 'Footer data in the engine', agent: 'builder', skills: [], files: [], model: 'opus', model_reason: 'Touches the protocol' },
    { id: 'card', title: 'Footer card', agent: 'builder', skills: [], files: [], model: 'sonnet', model_reason: 'UI tweak in one view' },
  ],
  checkers: [{ step: 'review', model: 'sonnet', model_reason: 'Small diff' }],
}

const WORKFLOW = 'name: Delivery\nsteps:\n  - id: plan\n    type: agent\n    agent: lead\n  - id: build\n    type: spawn\n    agent: builder\n  - id: review\n    type: agent\n    agent: checker\n'
const HOLD = JSON.stringify({ hold: { reason: 'plan_approval', stepId: 'plan', runStepId: 900, requestId: 950, message: 'Approve the plan', handledBy: 'user' } })

async function showPlanCard(handlers = {}) {
  server = await startFixture(handlers)
  await renderApp(server)
  server.pushChanges([
    upsert('task', 70, { projectId: 1, title: 'Tidy the footer', body: '', status: 'running', kind: 'task', parentChatId: 3, createdAt: '2026-11-25 14:59:00.000', updatedAt: '2026-11-25 15:05:00.000' }),
    upsert('run', 77, {
      projectId: 1, taskId: 70, workflow: 'delivery', currentStep: 'plan', status: 'waitingOnYou', startedAt: '2026-11-25 15:00:00.000', title: 'Tidy the footer',
      workflowSnapshot: WORKFLOW, engineState: HOLD, baseBranch: 'main', costUSD: 0,
    }),
    upsert('runStep', 900, {
      runId: 77, stepId: 'plan', iteration: 1, status: 'waitingOnYou', outcome: 'done', output: JSON.stringify({ plan: PLAN, summary: PLAN.summary }), costUSD: 0,
      startedAt: '2026-11-25 15:01:00.000', endedAt: null,
    }),
    upsert('chatRequest', 950, { projectId: 1, taskId: 70, runId: 77, kind: 'plan_approval', title: 'Approve the plan for “Tidy the footer”', body: 'Plan text', status: 'open', createdAt: '2026-11-25 15:05:00.000' }),
  ])
  act(() => useApp.getState().openChat(70))
  return await screen.findByRole('region', { name: 'Plan approval' })
}

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

describe('Plan models', () => {
  it('lists builders and checkers with their models and the crew pair of their provider', () => {
    expect(planWorkers(PLAN).map((worker) => [worker.id, worker.kind, worker.model])).toEqual([
      ['engine', 'builder', 'opus'], ['card', 'builder', 'sonnet'], ['review', 'checker', 'sonnet'],
    ])
    expect(crewChoices(PLAN)).toEqual(['opus', 'sonnet'])
    expect(crewChoices({ summary: '', tasks: [{ id: 'a', title: 'A', model: 'agy:gemini-4-carbon-medium' }] })).toEqual(['agy:gemini-4-neon-medium', 'agy:gemini-4-carbon-medium'])
    expect(crewChoices({ summary: '', tasks: [{ id: 'a', title: 'A' }] })).toEqual([])
    const switched = withModels(PLAN, { card: 'opus', review: 'opus' })
    expect(planModels(switched)).toEqual({ engine: 'opus', card: 'opus', review: 'opus' })
  })

  it('reads the newest plan from the run’s steps', () => {
    const step = { id: 1, runId: 77, stepId: 'plan', iteration: 1, status: 'succeeded', outcome: null, costUSD: 0, startedAt: new Date(), endedAt: null }
    expect(heldPlan([{ ...step, output: JSON.stringify({ plan: PLAN }) }, { ...step, id: 2, output: '{"summary":"built"}' }], 77)?.tasks).toHaveLength(2)
    expect(heldPlan([{ ...step, output: 'not json' }], 77)).toBeNull()
  })

  it('sends the models with run.approvePlan only when given', async () => {
    const sent: Array<[string, unknown]> = []
    const run = commands({ send: async (name, args) => { sent.push([name, args]); return {} as never } })
    await run.approvePlan(77, PLAN, 950, { card: 'opus' })
    await run.approvePlan(77, PLAN)
    expect(sent).toEqual([
      ['run.approvePlan', { runID: 77, plan: PLAN, requestID: 950, models: { card: 'opus' } }],
      ['run.approvePlan', { runID: 77, plan: PLAN }],
    ])
  })
})

describe('Plan approval card', () => {
  it('shows each worker with its model and reason', async () => {
    const card = await showPlanCard()
    expect(within(card).getByText('Split the footer work in two.')).toBeInTheDocument()
    const footer = within(card).getByRole('radiogroup', { name: 'Model for Footer card' })
    expect(within(footer).getByRole('radio', { name: 'Sonnet' })).toHaveAttribute('aria-checked', 'true')
    expect(within(footer).getByRole('radio', { name: 'Opus' })).toHaveAttribute('aria-checked', 'false')
    expect(within(card).getByText('UI tweak in one view')).toBeInTheDocument()
    expect(within(card).getByText('Touches the protocol')).toBeInTheDocument()
    expect(within(card).getByRole('radiogroup', { name: 'Model for Step “review”' })).toBeInTheDocument()
  })

  it('approves with the shown models, including a switched one', async () => {
    const card = await showPlanCard({ 'run.approvePlan': () => ({}) })
    const user = userEvent.setup()
    await user.click(within(within(card).getByRole('radiogroup', { name: 'Model for Footer card' })).getByRole('radio', { name: 'Opus' }))
    expect(within(within(card).getByRole('radiogroup', { name: 'Model for Footer card' })).getByRole('radio', { name: 'Opus' })).toHaveAttribute('aria-checked', 'true')
    await user.click(within(card).getByRole('button', { name: 'Approve' }))
    await waitFor(() => expect(lastCommand('run.approvePlan')).toBeDefined())
    const args = lastCommand('run.approvePlan')!.args as { runID: number; requestID: number; models: Record<string, string>; plan: Plan }
    expect(args.runID).toBe(77)
    expect(args.requestID).toBe(950)
    expect(args.models).toEqual({ engine: 'opus', card: 'opus', review: 'sonnet' })
    expect(args.plan.tasks.map((task) => task.model)).toEqual(['opus', 'opus'])
  })
})
