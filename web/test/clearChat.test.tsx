import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { slashSuggestions } from '../src/commands'
import { CLEAR_CHAT, CLEARED_HISTORY } from '../src/protocol'
import { selectRecords, useApp } from '../src/store'
import { chatThread } from '../src/thread'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

const COMMANDER_CHAT = 1
const PILOT_CHAT = 3
const FIRST_CLEAR = '2026-11-25 13:50:00.000'
const SECOND_CLEAR = '2026-11-25 14:30:00.000'

const HISTORY = {
  sections: [
    { clearedAt: '2026-11-25T14:30:00Z', messages: [
      { id: 300, projectId: 1, taskId: 1, kind: 'note', text: 'Chat cleared', createdAt: '2026-11-25T13:50:00Z', clearedAt: '2026-11-25T14:30:00Z' },
      { id: 301, projectId: 1, taskId: 1, kind: 'user', text: 'What is left before launch?', createdAt: '2026-11-25T14:00:00Z', clearedAt: '2026-11-25T14:30:00Z' },
    ] },
    { clearedAt: '2026-11-25T13:50:00Z', messages: [
      { id: 1, projectId: 1, taskId: 1, kind: 'user', text: 'Rate-limit the public API before the launch', createdAt: '2026-11-25T13:30:00Z', clearedAt: '2026-11-25T13:50:00Z' },
      { id: 2, projectId: 1, taskId: 1, kind: 'agent', text: 'I need one decision before I write the spec.', createdAt: '2026-11-25T13:40:00Z', clearedAt: '2026-11-25T13:50:00Z' },
    ] },
  ],
}

function clearedRows() {
  return [
    upsert('task', COMMANDER_CHAT, {
      projectId: 1, title: 'Rate-limit the public API before the launch', source: 'chat', status: 'waitingOnYou', kind: 'chat',
      createdAt: '2026-11-25 13:30:00.000', updatedAt: SECOND_CLEAR, lastClearedAt: SECOND_CLEAR,
    }),
    upsert('chatMessage', 1, { projectId: 1, taskId: 1, kind: 'user', text: 'Rate-limit the public API before the launch', createdAt: '2026-11-25 13:30:00.000', clearedAt: FIRST_CLEAR }),
    upsert('chatMessage', 2, { projectId: 1, taskId: 1, kind: 'agent', text: 'I need one decision before I write the spec.', createdAt: '2026-11-25 13:40:00.000', clearedAt: FIRST_CLEAR }),
    upsert('chatMessage', 302, { projectId: 1, taskId: 1, kind: 'note', text: 'Chat cleared', createdAt: SECOND_CLEAR }),
  ]
}

describe('/clear', () => {
  it('offers /clear only in Commander and General chats', () => {
    expect(slashSuggestions('/cl', true).map((command) => command.title)).toEqual(['/clear'])
    expect(slashSuggestions('/', false).map((command) => command.title)).toEqual(['/onboarding'])
    expect(slashSuggestions('/cl', false)).toEqual([])
  })

  it('suggests /clear in the Commander chat and sends chat.clear, not a message', async () => {
    server = await startFixture({ [CLEAR_CHAT]: (args) => ({ id: args.chatID, projectId: 1, kind: 'chat', lastClearedAt: '2026-11-25T14:30:00Z' }) })
    await renderApp(server, COMMANDER_CHAT)
    const user = userEvent.setup()
    const box = screen.getByRole('textbox', { name: 'Message the Commander' })
    await user.type(box, '/cl')
    expect(within(screen.getByRole('listbox', { name: 'Commands' })).getByRole('option', { name: /\/clear Start this chat fresh/ })).toBeInTheDocument()
    await user.keyboard('{Tab}')
    expect(box).toHaveValue('/clear ')
    await user.click(screen.getByRole('button', { name: 'Send' }))

    await waitFor(() => expect(lastCommand(CLEAR_CHAT)?.args).toEqual({ chatID: COMMANDER_CHAT }))
    expect(lastCommand('chat.send')).toBeUndefined()
    await waitFor(() => expect(box).toHaveValue(''))
  })

  it('does not suggest /clear in a Pilot chat and refuses it when sent', async () => {
    server = await startFixture()
    await renderApp(server, PILOT_CHAT)
    const user = userEvent.setup()
    const box = screen.getByRole('textbox', { name: 'Message the Pilot' })
    await user.type(box, '/')
    const options = within(screen.getByRole('listbox', { name: 'Commands' })).getAllByRole('option')
    expect(options.map((option) => option.textContent)).not.toContain(expect.stringContaining('/clear'))
    await user.type(box, 'clear')
    expect(screen.queryByRole('listbox', { name: 'Commands' })).not.toBeInTheDocument()
    await user.click(screen.getByRole('button', { name: 'Send' }))

    expect(await screen.findByRole('alert')).toHaveTextContent('Couldn’t clear the chat: /clear works only in a project’s Commander chat or a General chat')
    expect(lastCommand(CLEAR_CHAT)).toBeUndefined()
    expect(lastCommand('chat.send')).toBeUndefined()
  })

  it('hides cleared messages and the Cleared history entry until the chat is cleared', async () => {
    server = await startFixture({ [CLEARED_HISTORY]: () => HISTORY })
    await renderApp(server, COMMANDER_CHAT)
    const log = screen.getByRole('log', { name: 'Chat with the Commander' })
    expect(within(log).getByText('Rate-limit the public API before the launch')).toBeInTheDocument()
    expect(within(log).queryByRole('button', { name: 'Cleared history' })).not.toBeInTheDocument()

    server.pushChanges(clearedRows())

    await waitFor(() => expect(within(log).getByRole('button', { name: 'Cleared history' })).toBeInTheDocument())
    expect(within(log).queryByText('Rate-limit the public API before the launch')).not.toBeInTheDocument()
    expect(within(log).getByText('Chat cleared')).toBeInTheDocument()
    const items = chatThread(selectRecords(useApp.getState()), COMMANDER_CHAT)
    expect(items.filter((item) => item.type !== 'question').map((item) => item.type === 'note' ? item.text : item.type)).toEqual(['Chat cleared'])
  })

  it('opens Cleared history with one section per clear, newest first', async () => {
    server = await startFixture({ [CLEARED_HISTORY]: () => HISTORY })
    await renderApp(server, COMMANDER_CHAT)
    server.pushChanges(clearedRows())
    const user = userEvent.setup()
    await user.click(await screen.findByRole('button', { name: 'Cleared history' }))

    const dialog = await screen.findByRole('dialog', { name: 'Cleared history' })
    await waitFor(() => expect(within(dialog).getAllByRole('heading', { level: 3 })).toHaveLength(2))
    expect(lastCommand(CLEARED_HISTORY)?.args).toEqual({ chatID: COMMANDER_CHAT })
    const [newest, oldest] = within(dialog).getAllByRole('region')
    expect(within(newest).getByText('What is left before launch?')).toBeInTheDocument()
    expect(within(oldest).getByText('Rate-limit the public API before the launch')).toBeInTheDocument()
    expect(within(oldest).getByText('I need one decision before I write the spec.')).toBeInTheDocument()
    await user.click(within(dialog).getByRole('button', { name: 'Close cleared history' }))
    expect(screen.queryByRole('dialog', { name: 'Cleared history' })).not.toBeInTheDocument()
  })
})
