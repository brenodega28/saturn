import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const at = '2026-12-28 15:00:00.000'

function task(id: number, title: string, extra: Record<string, unknown> = {}) {
  return [
    upsert('task', id, { projectId: 1, title, body: '', status: 'incoming', kind: 'task', parentChatId: 3, createdAt: at, updatedAt: at, ...extra }),
    upsert('chatMessage', id + 1000, { projectId: 1, taskId: id, kind: 'note', text: 'Created', createdAt: at }),
  ]
}

function finishedRun(runId: number, taskId: number) {
  return upsert('run', runId, {
    projectId: 1, taskId, workflow: 'delivery', status: 'succeeded', startedAt: at, endedAt: at, title: 'Done', workflowSnapshot: '', engineState: '{}', costUSD: 0,
  })
}

async function seedRoadmap() {
  server = await startFixture({})
  await renderApp(server)
  server.pushChanges([
    ...task(80, 'Ship the roadmap', { isMajorTask: 1 }),
    ...task(81, 'Add the API', { majorTaskId: 80 }),
    ...task(82, 'Build the screen', { majorTaskId: 80 }),
    ...task(83, 'Write the docs', { majorTaskId: 80 }),
    finishedRun(900, 81),
    ...task(90, 'Side quest'),
  ])
}

async function openDrawer() {
  const user = userEvent.setup()
  await user.click(screen.getByRole('button', { name: 'Open chats' }))
  return { user, drawer: screen.getByRole('navigation', { name: 'Chats' }) }
}

describe('major task in the chats drawer', () => {
  it('shows the major task with progress and keeps its children off the list', async () => {
    await seedRoadmap()
    const { drawer } = await openDrawer()
    const row = await within(drawer).findByRole('button', { name: /^Ship the roadmap,/ })
    expect(row).toHaveTextContent('1/3 merged')
    expect(within(drawer).queryByRole('button', { name: /^Add the API,/ })).toBeNull()
    expect(within(drawer).getByRole('button', { name: /^Side quest,/ })).toBeInTheDocument()
  })

  it('discloses the children and opens each chat on tap', async () => {
    await seedRoadmap()
    const { user, drawer } = await openDrawer()
    await within(drawer).findByRole('button', { name: /^Ship the roadmap,/ })
    await user.click(within(drawer).getByRole('button', { name: /3 tasks · 1\/3 merged/ }))
    const children = within(drawer).getByRole('list', { name: 'Tasks in this major task' })
    expect(within(children).getAllByRole('button', { name: /^(Add the API|Build the screen|Write the docs),/ })).toHaveLength(3)
    await user.click(within(children).getByRole('button', { name: /^Build the screen,/ }))
    await waitFor(() => expect(useApp.getState().chatID).toBe(82))
  })

  it('opens the major task chat from its own row', async () => {
    await seedRoadmap()
    const { user, drawer } = await openDrawer()
    await user.click(await within(drawer).findByRole('button', { name: /^Ship the roadmap,/ }))
    await waitFor(() => expect(useApp.getState().chatID).toBe(80))
  })
})

describe('roadmap spec card with a major task', () => {
  const tasks = [
    { key: 'api', title: 'Add the API', brief: '', dependsOn: [], workers: [], taskId: 81, status: 'running', stage: 'readyToMerge' },
    { key: 'screen', title: 'Build the screen', brief: '', dependsOn: ['api'], workers: [], taskId: 82, status: 'waitingOnYou' },
    { key: 'docs', title: 'Write the docs', brief: '', dependsOn: [], workers: [] },
  ]

  async function seedCard() {
    await seedRoadmap()
    server!.pushChanges([upsert('chatMessage', 980, {
      projectId: 1, taskId: 3, kind: 'specDraft', status: 'started', title: 'Roadmap', createdAt: at,
      text: JSON.stringify({ version: 1, criteria: 2, draftId: 'roadmap', majorTaskId: 80, tasks }),
    })])
    useApp.getState().openChat(3)
    return screen.findByRole('region', { name: 'Spec Roadmap' })
  }

  it('shows the live status of each task that has started and leaves the rest plain', async () => {
    const card = await seedCard()
    const items = within(card).getAllByRole('listitem').filter((item) => item.classList.contains('spec-task'))
    expect(items[0]).toHaveTextContent('Ready to merge')
    expect(items[1]).toHaveTextContent('Needs you')
    expect(within(items[2]).queryByRole('button', { name: /Open task/ })).toBeNull()
    expect(items[2].querySelector('.spec-task-stage')).toBeNull()
  })

  it('opens the major task and the tasks from the card', async () => {
    const card = await seedCard()
    const user = userEvent.setup()
    await user.click(within(card).getByRole('button', { name: 'Major task' }))
    await waitFor(() => expect(useApp.getState().chatID).toBe(80))
    useApp.getState().openChat(3)
    const again = await screen.findByRole('region', { name: 'Spec Roadmap' })
    await user.click(within(again).getByRole('button', { name: 'Open task Build the screen' }))
    await waitFor(() => expect(useApp.getState().chatID).toBe(82))
  })

  it('has no major task link without a major task', async () => {
    await seedRoadmap()
    server!.pushChanges([upsert('chatMessage', 981, {
      projectId: 1, taskId: 3, kind: 'specDraft', status: 'open', title: 'Plain', createdAt: at,
      text: JSON.stringify({ version: 1, criteria: 1, tasks: [tasks[2]] }),
    })])
    useApp.getState().openChat(3)
    const card = await screen.findByRole('region', { name: 'Spec Plain' })
    expect(within(card).queryByRole('button', { name: 'Major task' })).toBeNull()
  })
})
