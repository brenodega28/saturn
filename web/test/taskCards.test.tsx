import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import type { Chat, ChatMessage, ChatRequest, Records } from '../src/records'
import { useApp } from '../src/store'
import { chatThread } from '../src/thread'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

const at = (minute: number) => new Date(Date.UTC(2026, 11, 10, 10, minute))

function chat(id: number, extra: Partial<Chat> = {}): Chat {
  return {
    id, projectId: 1, title: `Chat ${id}`, status: 'running', closedAt: null, closeReason: null, finishedAt: null, viewedAt: null, chatModel: null,
    chatEffort: null, planMode: null, grillLevel: null, autoMerge: false, kind: 'task', parentChatId: 1, machineDaemonId: null, createdAt: at(0), updatedAt: at(0), ...extra,
  }
}

function request(id: number, taskId: number, kind: string, minute: number, extra: Partial<ChatRequest> = {}): ChatRequest {
  return {
    id, projectId: 1, taskId, runId: 9, agentId: null, kind, title: `Request ${id}`, body: '', status: 'open', response: null, questions: [],
    createdAt: at(minute), resolvedAt: null, ...extra,
  }
}

function permission(id: number, taskId: number, minute: number, status: string | null = 'pending'): ChatMessage {
  return {
    id, projectId: 1, taskId, kind: 'permission', text: 'Run npm test', title: null, status: null, runId: null, createdAt: at(minute),
    permissionRequestId: id * 10, permissionStatus: status, capability: 'shell',
  }
}

function records(chats: Chat[], requests: ChatRequest[], messages: ChatMessage[] = []): Records {
  return { projects: [], chats: [chat(1, { kind: 'chat', parentChatId: null }), ...chats], runs: [], agents: [], messages, requests, steps: [], usage: [], pins: [], evidence: [] }
}

const mirrored = (data: Records) => chatThread(data, 1).filter((item) => item.type === 'taskCard')

describe('chatThread mirrors child task cards', () => {
  it('wraps each live kind of an open child task', () => {
    const data = records([chat(2)], [
      request(10, 2, 'question', 1), request(11, 2, 'gate', 2), request(12, 2, 'approval', 3), request(13, 2, 'failure', 4),
      request(14, 2, 'loop_limit', 5), request(15, 2, 'notice', 6),
    ], [permission(20, 2, 7)])
    const cards = mirrored(data)
    expect(cards.map((card) => card.id)).toEqual(['task-2-r-10', 'task-2-r-11', 'task-2-r-12', 'task-2-r-13', 'task-2-r-14', 'task-2-r-15', 'task-2-m-20'])
    expect(cards.map((card) => card.type === 'taskCard' && card.item.type)).toEqual(['question', 'approval', 'approval', 'problem', 'problem', 'note', 'permission'])
  })

  it('leaves out resolved requests and answered permissions', () => {
    const data = records([chat(2)], [request(10, 2, 'question', 1, { status: 'answered' }), request(11, 2, 'notice', 2, { status: 'dismissed' })], [permission(20, 2, 3, 'allowed')])
    expect(mirrored(data)).toEqual([])
  })

  it('leaves out closed tasks and other chats', () => {
    const data = records(
      [chat(2, { closedAt: at(5) }), chat(3, { closeReason: 'dropped' }), chat(4, { parentChatId: 5 }), chat(5, { kind: 'chat', parentChatId: null })],
      [request(10, 2, 'question', 1), request(11, 3, 'question', 2), request(12, 4, 'question', 3)],
    )
    expect(mirrored(data)).toEqual([])
    expect(chatThread(data, 5).filter((item) => item.type === 'taskCard').map((item) => item.id)).toEqual(['task-4-r-12'])
  })

  const spend = (id: number, milestone: number, minute: number) => request(id, 2, 'notice', minute, { title: `This chat has passed $${milestone}` })

  it.each([10, 25, 50, 75, 100])('leaves out the $%i spend notice and keeps it in the task’s own chat', (milestone) => {
    const data = records([chat(2)], [spend(10, milestone, 1)])
    expect(mirrored(data)).toEqual([])
    expect(chatThread(data, 2)).toContainEqual(expect.objectContaining({ id: 'r-10', type: 'note', text: `This chat has passed $${milestone}` }))
  })

  it('orders groups without counting spend notices', () => {
    const data = records([chat(2), chat(3)], [spend(10, 10, 1), request(11, 3, 'question', 2), request(12, 2, 'question', 3)])
    expect(mirrored(data).map((item) => item.id)).toEqual(['task-3-r-11', 'task-2-r-12'])
  })

  it('still mirrors other notices', () => {
    const data = records([chat(2)], [request(10, 2, 'notice', 1, { title: 'This chat has passed its review' })])
    expect(mirrored(data).map((item) => item.id)).toEqual(['task-2-r-10'])
  })

  it('leaves spend notices out of the General chat', () => {
    const data = records([chat(2, { projectId: 9, parentChatId: 8 }), chat(8, { projectId: 9, title: 'General', kind: 'chat', parentChatId: null })], [spend(10, 50, 1), request(11, 2, 'question', 2)])
    expect(chatThread(data, 8).filter((item) => item.type === 'taskCard').map((item) => item.id)).toEqual(['task-2-r-11'])
  })

  it('groups by task, oldest group first, below the chat’s own items', () => {
    const data = records([chat(2), chat(3)], [request(10, 3, 'question', 1), request(11, 2, 'question', 2), request(12, 3, 'notice', 3), request(13, 1, 'question', 9)])
    expect(chatThread(data, 1).map((item) => item.id)).toEqual(['r-13', 'task-3-r-10', 'task-3-r-12', 'task-2-r-11'])
  })
})

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const lastCommand = (name: string) => server!.commands.filter((command) => command.name === name).at(-1)

async function showMirror(handlers = {}) {
  server = await startFixture(handlers)
  await renderApp(server)
  server.pushChanges([
    upsert('task', 70, { projectId: 1, title: 'Tidy the footer', body: '', status: 'running', kind: 'task', parentChatId: 3, createdAt: '2026-11-25 14:59:00.000', updatedAt: '2026-11-25 15:05:00.000' }),
    upsert('chatRequest', 950, { projectId: 1, taskId: 70, runId: 77, kind: 'question', title: 'Which footer?', body: '', status: 'open', createdAt: '2026-11-25 15:05:00.000' }),
    upsert('chatMessage', 960, {
      projectId: 1, taskId: 70, kind: 'permission', text: 'Run npm test', permissionRequestId: 33, permissionStatus: 'pending', capability: 'shell', createdAt: '2026-11-25 15:06:00.000',
    }),
  ])
}

describe('mirrored task cards in the Commander chat', () => {
  it('answers a mirrored question with the task’s request id and links to the task', async () => {
    await showMirror({ 'approval.answerQuestion': () => ({}) })
    const question = await screen.findByRole('region', { name: 'Question from the chat' })
    expect(screen.getAllByRole('link', { name: 'Tidy the footer' })[0]).toHaveAttribute('href', '#chat-70')
    const user = userEvent.setup()
    await user.type(within(question).getByRole('textbox', { name: 'Your answer' }), 'The slim one')
    await user.click(within(question).getByRole('button', { name: 'Send answer' }))
    await waitFor(() => expect(lastCommand('approval.answerQuestion')?.args).toEqual({ requestID: 950, text: 'The slim one' }))
  })

  it('allows a mirrored permission with the task’s permission request id', async () => {
    await showMirror({ 'approval.answerPermission': () => ({}) })
    const card = await screen.findByRole('region', { name: 'Permission request' })
    await userEvent.setup().click(within(card).getByRole('button', { name: 'Allow' }))
    await waitFor(() => expect(lastCommand('approval.answerPermission')?.args).toEqual({ permissionRequestID: 33, decision: 'allow' }))
  })

  it('sends a mirrored gate to run.resolveGates with the task’s run', async () => {
    await showMirror({ 'run.resolveGates': () => ({}) })
    server!.pushChanges([upsert('chatRequest', 951, { projectId: 1, taskId: 70, runId: 77, kind: 'gate', title: 'Gate findings', body: 'Unused import', status: 'open', createdAt: '2026-11-25 15:07:00.000' })])
    const gate = await screen.findByRole('region', { name: 'Approval' })
    await userEvent.setup().click(within(gate).getByRole('button', { name: 'Allow and continue' }))
    await waitFor(() => expect(lastCommand('run.resolveGates')?.args).toEqual({ runID: 77, proceed: true, requestID: 951 }))
  })

  it('opens the task from its header', async () => {
    await showMirror()
    await screen.findByRole('region', { name: 'Question from the chat' })
    await userEvent.setup().click(screen.getAllByRole('link', { name: 'Tidy the footer' })[0])
    expect(useApp.getState().chatID).toBe(70)
  })
})
