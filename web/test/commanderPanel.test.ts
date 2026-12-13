import { describe, expect, it } from 'vitest'
import type { ChatSummary } from '../src/chats'
import { projectSpend, taskGroups } from '../src/commanderPanel'
import type { Records } from '../src/records'

function task(id: number, projectID: number, stage: ChatSummary['stage'], kind: 'task' | 'chat' = 'task', global = false): ChatSummary {
  return {
    chat: { id, kind, title: `t${id}` }, project: { id: projectID, kind: global ? 'global' : 'project', name: `p${projectID}` }, stage, lastActivity: new Date(2026, 10, id),
  } as unknown as ChatSummary
}

describe('taskGroups', () => {
  const open = [task(1, 1, 'building'), task(2, 1, 'stuck'), task(3, 1, 'readyToMerge'), task(4, 2, 'needsYou'), task(5, 1, 'finished'), task(6, 1, 'building', 'chat'), task(7, 1, 'idle')]

  it('groups a project’s tasks in display order and skips chats and idle tasks', () => {
    expect(taskGroups(open, 1).map((group) => [group.id, group.tasks.map((item) => item.chat.id)])).toEqual([
      ['needsYou', [2]], ['running', [1]], ['ready', [3]], ['finished', [5]],
    ])
  })

  it('lists every project’s tasks for the General', () => {
    expect(taskGroups(open, null).find((group) => group.id === 'needsYou')?.tasks.map((item) => item.chat.id)).toEqual([4, 2])
  })
})

describe('projectSpend', () => {
  const now = new Date(2026, 10, 25, 15)
  const records = {
    runs: [{ id: 1, projectId: 1 }, { id: 2, projectId: 2 }], agents: [],
    usage: [
      { runId: 1, agentId: null, costUSD: 2, recordedAt: new Date(2026, 10, 25, 9) },
      { runId: 1, agentId: null, costUSD: 3, recordedAt: new Date(2026, 10, 24, 9) },
      { runId: 2, agentId: null, costUSD: 5, recordedAt: new Date(2026, 10, 25, 10) },
    ],
  } as unknown as Records

  it('splits today from the week per project and sums all projects for the General', () => {
    expect(projectSpend(records, 1, now)).toEqual({ today: 2, week: 5 })
    expect(projectSpend(records, null, now)).toEqual({ today: 7, week: 10 })
  })
})
