import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { chatOwner } from '../src/chats'
import { noteParts } from '../src/components/ThreadRow'
import { selectRecords, useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

describe('noteParts', () => {
  it('keeps plain text as one part', () => {
    expect(noteParts('Run started')).toEqual([{ text: 'Run started' }])
  })

  it('splits out saturn chat links with an optional message id', () => {
    expect(noteParts('Created task “Docs” — saturn://chat/137')).toEqual([
      { text: 'Created task “Docs” — ' },
      { text: 'saturn://chat/137', chatID: 137 },
    ])
    expect(noteParts('Task “A” finished — saturn://chat/12?message=45. Next: saturn://chat/9')).toEqual([
      { text: 'Task “A” finished — ' },
      { text: 'saturn://chat/12?message=45', chatID: 12, messageID: 45 },
      { text: '. Next: ' },
      { text: 'saturn://chat/9', chatID: 9 },
    ])
  })

  it('ignores links that are not chat links', () => {
    expect(noteParts('see saturn://run/4 and https://example.com')).toEqual([{ text: 'see saturn://run/4 and https://example.com' }])
  })
})

describe('Chat notes and queued messages', () => {
  it('opens the linked chat when a task link in a note is tapped', async () => {
    server = await startFixture()
    await renderApp(server)
    server.pushChanges([upsert('chatMessage', 700, { projectId: 1, taskId: 3, kind: 'note', text: 'Created task “Rate-limit” — saturn://chat/1', createdAt: '2026-11-25 15:00:00.000' })])
    const log = screen.getByRole('log', { name: 'Chat with the Pilot' })
    const link = await within(log).findByRole('link', { name: 'saturn://chat/1' })
    expect(within(log).getByText(/Created task “Rate-limit” —/)).toBeInTheDocument()
    await userEvent.setup().click(link)
    expect(screen.getByRole('heading', { name: 'Rate-limit the public API before the launch' })).toBeInTheDocument()
  })

  it('marks queued user bubbles until the Commander picks them up', async () => {
    server = await startFixture()
    await renderApp(server)
    const owner = chatOwner(selectRecords(useApp.getState()), 3)!
    const live = (ids: number[]) => ({
      drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3,
      environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true },
      agents: [owner.id, { canResume: false, isUpdatingMemory: false, setupFailed: false, isQueued: false, isSettingUp: false, isRunning: true, isStopping: false, queuedMessages: ids.map(String), queuedMessageIds: ids }],
    })
    server.pushChanges([
      upsert('chatMessage', 610, { projectId: 1, taskId: 3, kind: 'user', text: 'First follow-up', createdAt: '2026-11-25 15:00:00.000' }),
      upsert('chatMessage', 611, { projectId: 1, taskId: 3, kind: 'user', text: 'Second follow-up', createdAt: '2026-11-25 15:00:01.000' }),
    ])
    server.pushLive(live([610, 611]))
    const log = screen.getByRole('log', { name: 'Chat with the Pilot' })
    await waitFor(() => expect(within(log).getAllByRole('img', { name: 'Queued, not read yet' })).toHaveLength(2))
    expect(within(log).getByText('In mobile, create a hamburger icon with animation that opens a menu').closest('.user-message')).toBeNull()

    server.pushLive(live([611]))
    await waitFor(() => expect(within(log).getAllByRole('img', { name: 'Queued, not read yet' })).toHaveLength(1))
    expect(within(log).getByText('Second follow-up').closest('.user-message')).not.toBeNull()

    server.pushLive(live([]))
    await waitFor(() => expect(within(log).queryByRole('img', { name: 'Queued, not read yet' })).not.toBeInTheDocument())
  })
})
