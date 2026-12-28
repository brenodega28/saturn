import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { chatStage, waitingLabel, waitingOnTitles } from '../src/chats'
import type { Chat } from '../src/records'
import { useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const at = '2026-11-25 15:00:00.000'

function task(id: number, title: string, dependsOn: number[] | null) {
  return upsert('task', id, {
    projectId: 1, title, body: '', status: 'incoming', kind: 'task', parentChatId: 3, createdAt: at, updatedAt: at,
    dependsOnTaskIds: dependsOn ? JSON.stringify(dependsOn) : null,
  })
}

function note(id: number, taskId: number) {
  return upsert('chatMessage', id, { projectId: 1, taskId, kind: 'note', text: 'Created', createdAt: at })
}

function merged(runId: number, taskId: number) {
  return upsert('run', runId, {
    projectId: 1, taskId, workflow: 'delivery', status: 'succeeded', startedAt: at, endedAt: at, mergedAt: at, title: 'Done', workflowSnapshot: '', engineState: '{}', costUSD: 0,
  })
}

async function seed(extra: Array<ReturnType<typeof upsert>> = []) {
  server = await startFixture({ 'chat.dependents': () => ({ dependents: [] }), 'chat.delete': () => ({}) })
  await renderApp(server)
  server.pushChanges([
    task(71, 'Add the API', null), note(171, 71),
    task(72, 'Build the screen', [71]), note(172, 72),
    task(73, 'Ship the docs', [71, 74]), note(173, 73),
    task(74, 'Write the tests', null), note(174, 74),
    ...extra,
  ])
}

describe('waiting stage', () => {
  it('waits while a dependency is unmerged and has no run', () => {
    expect(chatStage({ waitingOn: ['A'] })).toBe('waiting')
    expect(chatStage({ waitingOn: ['A'], latestRun: { status: 'running' } })).toBe('building')
    expect(chatStage({ waitingOn: [] })).toBe('idle')
    expect(chatStage({ waitingOn: ['A'], isClosed: true })).toBe('done')
  })

  it('words the badge with the first title and a count of the rest', () => {
    expect(waitingLabel(['A'])).toBe('Waiting on A')
    expect(waitingLabel(['A', 'B', 'C'])).toBe('Waiting on A +2')
  })

  it('lists only dependencies that have not merged', () => {
    const chats = [{ id: 1, title: 'A' }, { id: 2, title: 'B' }] as Chat[]
    const runs = [{ taskId: 1, mergedAt: new Date() }]
    expect(waitingOnTitles({ dependsOnTaskIds: [1, 2] }, chats, runs)).toEqual(['B'])
    expect(waitingOnTitles({ dependsOnTaskIds: null }, chats, runs)).toEqual([])
  })
})

describe('waiting badge', () => {
  it('shows on the chat heading and the task pane', async () => {
    await seed()
    useApp.getState().openChat(72)
    const heading = await screen.findByRole('heading', { name: 'Build the screen' })
    expect(heading.closest('.chat-heading')).toHaveTextContent('Waiting on Add the API')
    await userEvent.setup().click(screen.getByRole('button', { name: 'Open task details' }))
    const pane = screen.getByRole('complementary', { name: 'Chat details' })
    expect(within(pane).getByText('Waiting on Add the API')).toBeInTheDocument()
  })

  it('counts several pending dependencies and clears once they merge', async () => {
    await seed()
    useApp.getState().openChat(73)
    const heading = await screen.findByRole('heading', { name: 'Ship the docs' })
    expect(heading.closest('.chat-heading')).toHaveTextContent('Waiting on Add the API +1')
    server!.pushChanges([merged(900, 71), merged(901, 74)])
    await waitFor(() => expect(heading.closest('.chat-heading')).not.toHaveTextContent('Waiting on'))
  })

  it('shows on the task row in the chats drawer', async () => {
    await seed()
    await userEvent.setup().click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    expect(await within(drawer).findByRole('button', { name: /^Build the screen, Waiting on Add the API/ })).toBeInTheDocument()
  })
})

describe('roadmap spec card', () => {
  it('lists each task with its dependencies and workers', async () => {
    const tasks = [
      { key: 'api', title: 'Add the API', brief: 'Endpoints first.', dependsOn: [], workers: [{ role: 'builder', name: 'Ada', model: 'opus' }] },
      { key: 'screen', title: 'Build the screen', brief: 'Uses the API.', dependsOn: ['api'], workers: [{ role: 'checker', name: 'Lin' }] },
    ]
    await seed([upsert('chatMessage', 980, {
      projectId: 1, taskId: 3, kind: 'specDraft', status: 'open', title: 'Roadmap', createdAt: at,
      text: JSON.stringify({ version: 1, criteria: 2, draftId: 'roadmap', tasks }),
    })])
    useApp.getState().openChat(3)
    const card = await screen.findByRole('region', { name: 'Spec Roadmap' })
    const list = within(card).getByRole('list', { name: 'Roadmap tasks' })
    const [first, second] = within(list).getAllByRole('listitem', {}).filter((item) => item.classList.contains('spec-task'))
    expect(first).toHaveTextContent('Add the API')
    expect(first).toHaveTextContent('Starts right away')
    expect(first).toHaveTextContent('Ada')
    expect(second).toHaveTextContent('Depends on Add the API')
    expect(second).toHaveTextContent('Lin')
  })
})

describe('delete warning', () => {
  async function openDelete() {
    useApp.getState().openChat(72)
    await screen.findByRole('heading', { name: 'Build the screen' })
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open task details' }))
    const pane = screen.getByRole('complementary', { name: 'Chat details' })
    await user.click(within(pane).getByRole('button', { name: 'Delete task' }))
    return { user, pane }
  }

  const sent = (name: string) => server!.commands.filter((command) => command.name === name)

  it('asks for dependents, lists them, and confirming sends withDependents', async () => {
    await seed()
    server!.handlers['chat.dependents'] = () => ({ dependents: [{ id: 73, title: 'Ship the docs' }] })
    const { user, pane } = await openDelete()
    const warning = await within(pane).findByRole('alertdialog')
    expect(sent('chat.dependents')[0].args).toEqual({ chatID: 72 })
    expect(within(warning).getByText('Ship the docs')).toBeInTheDocument()
    expect(sent('chat.delete')).toHaveLength(0)
    await user.click(within(warning).getByRole('button', { name: 'Delete 2 tasks' }))
    await waitFor(() => expect(sent('chat.delete')[0].args).toEqual({ chatID: 72, withDependents: true }))
  })

  it('does nothing when the warning is cancelled', async () => {
    await seed()
    server!.handlers['chat.dependents'] = () => ({ dependents: [{ id: 73, title: 'Ship the docs' }] })
    const { user, pane } = await openDelete()
    await user.click(await within(pane).findByRole('button', { name: 'Cancel' }))
    expect(within(pane).queryByRole('alertdialog')).toBeNull()
    expect(sent('chat.delete')).toHaveLength(0)
  })

  it('deletes without withDependents when nothing depends on the task', async () => {
    await seed()
    const { user, pane } = await openDelete()
    const warning = await within(pane).findByRole('alertdialog')
    expect(within(warning).queryByRole('list')).toBeNull()
    await user.click(within(warning).getByRole('button', { name: 'Delete task' }))
    await waitFor(() => expect(sent('chat.delete')[0].args).toEqual({ chatID: 72 }))
  })
})
