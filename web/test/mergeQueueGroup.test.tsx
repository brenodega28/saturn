import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { commanderBadge, groupChats, isHiddenAgent, mergeReportState, queueEntryOf } from '../src/chats'
import type { LiveStateWire, MergeQueueEntry, MergeQueueState } from '../src/protocol'
import { emptyLive } from '../src/protocol'
import type { Chat, ChatMessage, Records } from '../src/records'
import { readRecords } from '../src/records'
import { selectGroups, selectRecords, useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const BASE: LiveStateWire = {
  drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3, mcpReady: true, startedAt: '2026-11-25T09:00:00Z',
  environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true }, agents: [],
}

function entry(taskId: number, projectId: number, state: MergeQueueState, position: number): MergeQueueEntry {
  return { id: taskId, projectId, taskId, runId: taskId, title: `Task ${taskId}`, state, position, conflictFiles: [] }
}

describe('Merge Queue group', () => {
  const at = new Date(Date.UTC(2026, 11, 11, 10))

  it('pulls queued tasks out of their stage group, in queue order, and drops merged ones', () => {
    const groups = groupChats([
      { id: 'merging', stage: 'queuedToMerge' as const, lastActivity: at, queueEntry: entry(1, 1, 'merging', 1) },
      { id: 'held', stage: 'queuedToMerge' as const, lastActivity: at, queueEntry: entry(2, 1, 'held', 3) },
      { id: 'resolving', stage: 'needsYou' as const, lastActivity: at, queueEntry: entry(3, 1, 'resolving', 2) },
      { id: 'other-project', stage: 'queuedToMerge' as const, lastActivity: at, queueEntry: entry(4, 2, 'failed', 1) },
      { id: 'merged', stage: 'finished' as const, lastActivity: at, queueEntry: entry(5, 1, 'merged', 4) },
      { id: 'building', stage: 'building' as const, lastActivity: at, queueEntry: null },
    ])
    expect(groups.mergeQueue.map((item) => item.id)).toEqual(['merging', 'other-project', 'resolving', 'held'])
    expect(groups.needsYou).toEqual([])
    expect(groups.finished.map((item) => item.id)).toEqual(['merged'])
    expect(groups.inProgress.map((item) => item.id)).toEqual(['building'])
  })

  it('finds a task’s live queue entry by task and project, never for a Commander chat', () => {
    const live = { ...emptyLive(), mergeQueue: [entry(7, 1, 'queued', 1), entry(8, 1, 'merged', 2)] }
    const chat = (id: number, kind: string) => ({ id, projectId: 1, kind }) as Pick<Chat, 'id' | 'projectId' | 'kind'>
    expect(queueEntryOf(chat(7, 'task'), live)?.state).toBe('queued')
    expect(queueEntryOf(chat(8, 'task'), live)).toBeNull()
    expect(queueEntryOf(chat(7, 'chat'), live)).toBeNull()
    expect(queueEntryOf({ id: 7, projectId: 2, kind: 'task' } as Chat, live)).toBeNull()
  })

  it('reads merge reports and hides the merge agent', () => {
    expect(mergeReportState('merge-report:12:needs-user')).toBe('needs-user')
    expect(mergeReportState('merge-report:12:resolved')).toBe('resolved')
    expect(mergeReportState('task-report:12:finished')).toBeNull()
    expect(isHiddenAgent({ role: 'merger' })).toBe(true)
    expect(isHiddenAgent({ role: 'builder' })).toBe(false)
    const chat = { id: 1, viewedAt: null, createdAt: new Date(0) } as unknown as Chat
    const message = (title: string) => ({ taskId: 1, kind: 'note', title, createdAt: new Date(1000) }) as unknown as ChatMessage
    expect(commanderBadge({ messages: [message('merge-report:4:needs-user')] } as unknown as Records, chat)).toBe('needsYou')
    expect(commanderBadge({ messages: [message('merge-report:4:resolved')] } as unknown as Records, chat)).toBe('unread')
  })

  it('shows queued tasks under Merge Queue in the drawer with their state, and moves them on when merged', async () => {
    server = await startFixture()
    await renderApp(server)
    server.pushChanges([upsert('agent', 99, {
      projectId: 2, role: 'merger', name: 'Merge agent', status: 'working', model: 'opus', task: '', readOnly: 1, isPinned: 0,
      inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, cacheWriteTokens: 0, costUSD: 0.8, sessionCostUSD: 0, sessionOutputTokens: 0,
      skills: '[]', createdAt: '2026-11-25 13:30:00.000', updatedAt: '2026-11-25 13:30:00.000',
    })])
    server.pushLive({ ...BASE, mergeQueue: [entry(4, 2, 'resolving', 1), entry(9, 3, 'queued', 1)] })
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    const ensemble = await screen.findByRole('region', { name: 'ensemble Merge queue' })
    const perigee = within(drawer).getByRole('region', { name: 'perigee Merge queue' })
    expect(within(drawer).queryByRole('region', { name: 'Merge Queue' })).toBeNull()
    expect(within(ensemble).getByRole('button', { name: /^Check the deploy script on the build box, Resolving, / })).toBeInTheDocument()
    expect(within(perigee).getByRole('button', { name: /^Add a CHANGELOG entry for 2.4, Queued, / })).toBeInTheDocument()
    expect(within(ensemble).queryByText('Queued')).toBeNull()
    expect(within(drawer).getAllByRole('button', { name: /^Add a CHANGELOG entry for 2.4/ })).toHaveLength(1)
    const group = drawer
    await waitFor(() => expect(readRecords(useApp.getState().session!.replica).agents.some((agent) => agent.role === 'merger')).toBe(true))
    expect(selectRecords(useApp.getState()).agents.some((agent) => agent.role === 'merger')).toBe(false)
    expect(selectGroups(useApp.getState()).needsYou.some((summary) => summary.chat.id === 9)).toBe(false)

    await user.click(within(drawer).getByRole('button', { name: 'Collapse perigee' }))
    expect(within(drawer).getByRole('img', { name: '1 task in the merge queue' })).toBeInTheDocument()
    expect(within(drawer).queryByRole('region', { name: 'perigee Merge queue' })).toBeNull()
    await user.click(within(drawer).getByRole('button', { name: 'Expand perigee' }))
    expect(within(drawer).queryByRole('img', { name: '1 task in the merge queue' })).toBeNull()

    server.pushLive({ ...BASE, mergeQueue: [entry(9, 3, 'queued', 1)] })
    await waitFor(() => expect(within(group).queryByText('Resolving')).toBeNull())
    expect(selectGroups(useApp.getState()).mergeQueue.map((summary) => summary.chat.id)).toEqual([9])

    server.pushLive({ ...BASE, mergeQueue: [] })
    await waitFor(() => expect(screen.queryByRole('region', { name: 'perigee Merge queue' })).toBeNull())
  })
})
