import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { chatSummaries, generalChat, commanderBadge, projectLabel, visibleProjects, withoutGlobal } from '../src/chats'
import { emptyLive } from '../src/protocol'
import type { Records } from '../src/records'
import { selectGroups, selectRecords, useApp } from '../src/store'
import { chatThread } from '../src/thread'
import type { FixtureServer } from './fixtureServer'
import { remove, upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

const GLOBAL_PROJECT = 900
const GENERAL_CHAT = 901
const at = '2026-11-25 15:00:00.000'

function globalRows() {
  return [
    upsert('project', GLOBAL_PROJECT, { name: 'All projects', path: '/Users/dev', isOpen: true, kind: 'global', settings: '{}', createdAt: at, lastOpenedAt: at }),
    upsert('task', GENERAL_CHAT, { projectId: GLOBAL_PROJECT, title: 'General', status: 'incoming', kind: 'chat', createdAt: at, updatedAt: at }),
  ]
}

function records(): Records {
  const date = new Date(at)
  const chat = (id: number, projectId: number, kind: 'chat' | 'task', parentChatId: number | null = null) => ({
    id, projectId, title: `Chat ${id}`, workflow: null, status: 'incoming', closedAt: null, closeReason: null, finishedAt: null, viewedAt: null,
    chatModel: null, chatEffort: null, kind, parentChatId, createdAt: date, updatedAt: date,
  })
  return {
    projects: [
      { id: 1, name: 'saturn', path: '/code/saturn', host: null, isOpen: true, runCommand: '', kind: 'project' },
      { id: 2, name: 'All projects', path: '/Users/dev', host: null, isOpen: true, runCommand: '', kind: 'global' },
    ],
    chats: [chat(10, 2, 'chat'), chat(11, 1, 'task', 10), chat(12, 2, 'chat')],
    runs: [], agents: [], requests: [], steps: [], usage: [],
    messages: [
      { id: 1, projectId: 1, taskId: 11, kind: 'note', text: 'Task started', title: null, status: null, workflow: null, runId: null, createdAt: date, attachments: null, permissionRequestId: null, permissionStatus: null, capability: null },
      { id: 2, projectId: 2, taskId: 12, kind: 'specDraft', text: JSON.stringify({ version: 2, criteria: 3, draftId: 'alpha', projectId: 1, projectName: 'saturn' }), title: 'Alpha', status: 'open', workflow: null, runId: null, createdAt: date, attachments: null, permissionRequestId: null, permissionStatus: null, capability: null },
    ],
  } as unknown as Records
}

describe('Global project in the records', () => {
  it('keeps the global project out of project lists and groups but keeps its chat reachable', () => {
    const data = records()
    expect(visibleProjects(data).map((project) => project.name)).toEqual(['saturn'])
    expect(generalChat(data)?.id).toBe(12)
    const summaries = chatSummaries(data, emptyLive())
    expect(summaries.open.map((summary) => summary.chat.id).sort()).toEqual([10, 11, 12])
    expect(withoutGlobal(summaries.open).map((summary) => summary.chat.id)).toEqual([11])
    const global = summaries.open.find((summary) => summary.chat.id === 12)!
    expect(projectLabel(global)).toBe('All projects')
  })

  it('badges the global row from unread task reports like the Mac app', () => {
    const data = records()
    const chat = generalChat(data)!
    expect(commanderBadge(data, chat)).toBe('none')
    const report = (state: string) => ({ ...data.messages[1], id: 9, kind: 'note', title: `task-report:11:${state}`, createdAt: new Date('2026-11-26T10:00:00Z') })
    expect(commanderBadge({ ...data, messages: [...data.messages, report('finished')] }, chat)).toBe('unread')
    expect(commanderBadge({ ...data, messages: [...data.messages, report('ready-to-merge')] }, chat)).toBe('readyToMerge')
    expect(commanderBadge({ ...data, messages: [...data.messages, report('needs-you')] }, chat)).toBe('needsYou')
    expect(commanderBadge({ ...data, messages: [...data.messages, report('needs-you')] }, { ...chat, viewedAt: new Date('2027-01-01T00:00:00Z') })).toBe('none')
  })

  it('reads the target project and draft id off a global spec card', () => {
    const items = chatThread(records(), 12)
    const spec = items.find((item) => item.type === 'spec')
    expect(spec?.type === 'spec' && spec.info).toMatchObject({ projectName: 'saturn', draftId: 'alpha', version: 2, criteria: 3 })
  })
})

describe('General in the chats drawer', () => {
  it('pins the General row above the groups and opens it with chat.generalChat', async () => {
    server = await startFixture({ 'chat.generalChat': () => ({ id: GENERAL_CHAT, projectId: GLOBAL_PROJECT, kind: 'chat' }) })
    await renderApp(server)
    server.pushChanges(globalRows())
    await waitFor(() => expect(selectRecords(useApp.getState()).projects.some((project) => project.kind === 'global')).toBe(true))
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    const row = within(drawer).getByRole('button', { name: /^General, all projects/ })
    const body = drawer.querySelector('.drawer-body')!
    expect(body.firstElementChild).toHaveAttribute('aria-label', 'Machines')
    expect(body.children[1]).toBe(row)
    expect(within(row).getByText('All projects')).toBeInTheDocument()
    expect(within(drawer).queryByRole('button', { name: /^General, Open/ })).not.toBeInTheDocument()
    expect(within(within(drawer).getByRole('group', { name: 'Filter by project' })).queryAllByRole('button').map((chip) => chip.textContent))
      .not.toContain('All projectsAll projects')
    expect(Object.values(selectGroups(useApp.getState())).flat().some((summary) => summary.chat.id === GENERAL_CHAT)).toBe(false)

    server.pushChanges([upsert('chatMessage', 960, { projectId: GLOBAL_PROJECT, taskId: GENERAL_CHAT, kind: 'note', title: 'task-report:1:needs-you', text: 'Task needs you', createdAt: '2027-01-01 10:00:00.000' })])
    await waitFor(() => expect(within(drawer).getByRole('button', { name: 'General, all projects, a task needs you' })).toBeInTheDocument())

    await user.click(within(drawer).getByRole('button', { name: /^General, all projects/ }))

    await waitFor(() => expect(lastCommand('chat.generalChat')?.args).toEqual({}))
    expect(await screen.findByRole('heading', { name: 'General', level: 1 })).toBeInTheDocument()
    expect(useApp.getState().chatID).toBe(GENERAL_CHAT)
  })

  it('opens the global chat when it is the only chat', async () => {
    server = await startFixture({ 'chat.generalChat': () => ({ id: GENERAL_CHAT, projectId: GLOBAL_PROJECT, kind: 'chat' }) })
    await renderApp(server, null)
    const chats = selectRecords(useApp.getState()).chats.map((chat) => chat.id)
    server.pushChanges([...chats.map((id) => remove('task', id)), ...globalRows()])
    await waitFor(() => expect(selectRecords(useApp.getState()).chats.map((chat) => chat.id)).toEqual([GENERAL_CHAT]))
    expect(await screen.findByRole('heading', { name: 'No chats yet' })).toBeInTheDocument()
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    await user.click(within(screen.getByRole('navigation', { name: 'Chats' })).getByRole('button', { name: /^General, all projects/ }))

    expect(await screen.findByRole('heading', { name: 'General', level: 1 })).toBeInTheDocument()
    expect(screen.queryByRole('heading', { name: 'No chats yet' })).not.toBeInTheDocument()
  })

  it('shows the target project on a global spec card and approves it with its draft id', async () => {
    server = await startFixture({ 'chat.approveSpec': () => 12 })
    await renderApp(server)
    server.pushChanges([
      ...globalRows(),
      upsert('chatMessage', 950, {
        projectId: GLOBAL_PROJECT, taskId: GENERAL_CHAT, kind: 'specDraft', title: 'Dark mode toggle', status: 'open', createdAt: at,
        text: JSON.stringify({ version: 1, criteria: 2, draftId: 'dark-mode', projectId: 1, projectName: 'ensemble' }),
      }),
      upsert('chatMessage', 951, { projectId: GLOBAL_PROJECT, taskId: GENERAL_CHAT, kind: 'note', title: 'task-report:1:finished', text: 'Task “Dark mode toggle” finished — saturn://chat/1', createdAt: at }),
    ])
    useApp.getState().openChat(GENERAL_CHAT)
    const spec = await screen.findByRole('region', { name: /Spec Dark mode toggle/ })
    expect(within(spec).getByText('in ensemble')).toBeInTheDocument()
    expect(screen.getByText(/Task “Dark mode toggle” finished —/)).toBeInTheDocument()
    await userEvent.setup().click(within(spec).getByRole('button', { name: 'Approve & start' }))
    await waitFor(() => expect(lastCommand('chat.approveSpec')?.args).toEqual({ chatID: GENERAL_CHAT, draftID: 'dark-mode' }))
  })
})
