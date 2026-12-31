import { waitFor } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { selectRecords, useApp } from '../src/store'
import { upsert } from './fixtureServer'
import { renderApp, server, startFixture } from './helpers'

const at = '2026-12-28 15:00:00.000'

function task(id: number, title: string, extra: Record<string, unknown>) {
  return upsert('task', id, { projectId: 1, title, body: '', status: 'incoming', kind: 'task', parentChatId: 3, createdAt: at, updatedAt: at, ...extra })
}

describe('major task records', () => {
  it('reads majorTaskId and isMajorTask and leaves them out for ordinary tasks', async () => {
    await startFixture({})
    await renderApp(server)
    server.pushChanges([
      task(80, 'Roadmap', { isMajorTask: 1 }),
      task(81, 'Part A', { majorTaskId: 80, isMajorTask: 0 }),
      task(82, 'Side', {}),
    ])
    await waitFor(() => expect(selectRecords(useApp.getState()).chats.some((chat) => chat.id === 82)).toBe(true))
    const chats = new Map(selectRecords(useApp.getState()).chats.map((chat) => [chat.id, chat]))
    expect(chats.get(80)?.isMajorTask).toBe(true)
    expect(chats.get(80)?.majorTaskId).toBeUndefined()
    expect(chats.get(81)?.majorTaskId).toBe(80)
    expect(chats.get(81)?.isMajorTask).toBeUndefined()
    expect(chats.get(82)?.majorTaskId).toBeUndefined()
    expect(chats.get(82)?.isMajorTask).toBeUndefined()
  })
})
