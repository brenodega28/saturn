import { describe, expect, it } from 'vitest'
import type { ChatStage, SidebarItem } from '../src/chats'
import { historyCounts, opensByDefault, projectMergeGroups, projectSections } from '../src/chats'
import type { MergeQueueState } from '../src/protocol'
import type { Chat, Project } from '../src/records'

const project = (id: number, name: string): Project => ({ id, name, path: `/code/${name}`, host: null, isOpen: true, runCommand: '', kind: 'project' } as Project)
const at = (minutes: number) => new Date(Date.UTC(2026, 11, 10, 9, minutes))
let nextID = 1

function item(projectId: number, kind: 'chat' | 'task', stage: ChatStage, minutes: number): SidebarItem {
  const chat = { id: nextID++, projectId, title: `chat ${nextID}`, kind, closedAt: null } as Chat
  return { chat, stage, lastActivity: at(minutes) }
}

const ids = (entries: { projectId: number }[]) => entries.map((entry) => entry.projectId)

describe('projectSections', () => {
  const projects = [project(1, 'alpha'), project(2, 'Beta'), project(3, 'gamma')]

  it('puts a needs-you project ahead of a newer running project', () => {
    const chats = [item(1, 'task', 'needsYou', 1), item(2, 'task', 'building', 50)]
    expect(ids(projectSections(projects, chats, false).projects)).toEqual([1, 2, 3])
  })

  it('does not promote a running project over a more recent idle one', () => {
    const chats = [item(1, 'task', 'idle', 50), item(2, 'task', 'inReview', 1)]
    const result = projectSections(projects, chats, false).projects
    expect(ids(result)).toEqual([1, 2, 3])
    expect(result.map((entry) => entry.rank)).toEqual([1, 1, 1])
  })

  it('puts a ready-to-merge project ahead of newer projects', () => {
    const chats = [item(1, 'task', 'readyToMerge', 1), item(2, 'task', 'idle', 50)]
    const result = projectSections(projects, chats, false).projects
    expect(ids(result)).toEqual([1, 2, 3])
    expect(result.map((entry) => entry.rank)).toEqual([0, 1, 1])
  })

  it('orders the attention tier by recency', () => {
    const chats = [item(1, 'task', 'needsYou', 1), item(3, 'task', 'stuck', 9), item(2, 'task', 'readyToMerge', 5)]
    expect(ids(projectSections(projects, chats, false).projects)).toEqual([3, 2, 1])
  })

  it('breaks ties by latest activity, then by name ignoring case', () => {
    const chats = [item(1, 'task', 'building', 5), item(2, 'task', 'building', 9), item(3, 'task', 'building', 9)]
    expect(ids(projectSections(projects, chats, false).projects)).toEqual([2, 3, 1])
  })

  it('counts stuck as needs you and adds one for a needs-you Commander', () => {
    const chats = [item(1, 'task', 'stuck', 1), item(1, 'task', 'needsYou', 2), item(1, 'task', 'building', 3), item(1, 'chat', 'needsYou', 4), item(2, 'chat', 'building', 4)]
    const [first, second] = projectSections(projects, chats, false).projects
    expect([first.projectId, first.needsYouCount, first.runningCount]).toEqual([1, 3, 1])
    expect([second.projectId, second.needsYouCount, second.runningCount, second.rank]).toEqual([2, 0, 1, 1])
  })

  it('filters to needs-you projects and their needs-you chats with the total', () => {
    const chats = [item(1, 'task', 'stuck', 1), item(1, 'task', 'building', 2), item(1, 'chat', 'needsYou', 3), item(2, 'task', 'building', 4), item(3, 'task', 'needsYou', 5)]
    const result = projectSections(projects, chats, true)
    expect(ids(result.projects)).toEqual([3, 1])
    expect(result.projects[1].chats.map((entry) => entry.stage)).toEqual(['stuck'])
    expect(result.needsYouTotal).toBe(3)
    expect(projectSections(projects, chats, false).needsYouTotal).toBe(3)
  })

  it('leaves ready-to-merge, finished and closed chats out of project chats', () => {
    const chats = [item(1, 'task', 'readyToMerge', 1), item(1, 'task', 'finished', 2), item(1, 'task', 'done', 3), item(1, 'task', 'dropped', 4), item(1, 'task', 'queuedToMerge', 5), item(1, 'task', 'idle', 6)]
    expect(projectSections(projects, chats, false).projects[0].chats.map((entry) => entry.stage)).toEqual(['queuedToMerge', 'idle'])
  })

  it('gives a project with no active chats an empty list', () => {
    const result = projectSections(projects, [item(2, 'task', 'building', 1)], false)
    const idle = result.projects.find((entry) => entry.projectId === 3)!
    expect(idle.chats).toEqual([])
    expect(idle.rank).toBe(1)
    expect(opensByDefault(idle)).toBe(false)
    expect(opensByDefault(result.projects.find((entry) => entry.projectId === 2)!)).toBe(true)
  })

  it('orders chats by stage, then newest first', () => {
    const chats = [item(1, 'task', 'idle', 9), item(1, 'task', 'building', 1), item(1, 'task', 'building', 7), item(1, 'task', 'stuck', 2), item(1, 'task', 'needsYou', 3), item(1, 'task', 'inReview', 4)]
    expect(projectSections(projects, chats, false).projects[0].chats.map((entry) => `${entry.stage}${entry.lastActivity.getUTCMinutes()}`)).toEqual(['needsYou3', 'stuck2', 'building7', 'building1', 'inReview4', 'idle9'])
  })
})

describe('per-project merge groups', () => {
  const projects = [project(1, 'alpha'), project(2, 'Beta'), project(3, 'gamma')]
  const queuedItem = (projectId: number, state: MergeQueueState, position: number, minutes = 1): SidebarItem => {
    const base = item(projectId, 'task', 'queuedToMerge', minutes)
    return { ...base, queueEntry: { id: base.chat.id, projectId, taskId: base.chat.id, runId: 1, title: 't', state, position, conflictFiles: [] } }
  }

  it('splits queued and ready tasks per project, queue order first, each task once', () => {
    const second = queuedItem(1, 'queued', 2)
    const first = queuedItem(1, 'merging', 1)
    const other = queuedItem(2, 'held', 1)
    const ready = item(1, 'task', 'readyToMerge', 5)
    const idle = item(1, 'task', 'idle', 6)
    const result = projectSections(projects, [second, ready, idle, first, other], false)
    const alpha = result.projects.find((entry) => entry.projectId === 1)!
    const beta = result.projects.find((entry) => entry.projectId === 2)!
    expect(alpha.queued).toEqual([first, second])
    expect(alpha.ready).toEqual([ready])
    expect(alpha.chats).toEqual([idle])
    expect(beta.queued).toEqual([other])
    const all = result.projects.flatMap((entry) => [...entry.queued, ...entry.ready, ...entry.chats])
    expect(all).toHaveLength(5)
    expect(new Set(all).size).toBe(5)
  })

  it('counts queued tasks for the badge and ignores merged entries', () => {
    const merged = queuedItem(1, 'merged', 3)
    const result = projectSections(projects, [queuedItem(1, 'queued', 1), queuedItem(1, 'conflict', 2), merged], false)
    expect(result.projects[0].queuedCount).toBe(2)
    expect(result.projects.find((entry) => entry.projectId === 2)!.queuedCount).toBe(0)
  })

  it('does not rank a queued project up, needs-you and ready-to-merge are attention', () => {
    const queued = projectSections(projects, [queuedItem(2, 'queued', 1), item(1, 'task', 'idle', 50)], false).projects
    expect(queued.map((entry) => [entry.projectId, entry.rank])).toEqual([[1, 1], [2, 1], [3, 1]])
    expect(opensByDefault(queued[1])).toBe(true)
    const needsYou = projectSections(projects, [queuedItem(1, 'queued', 1), item(1, 'task', 'needsYou', 2)], false).projects[0]
    expect(needsYou.rank).toBe(0)
    expect(projectSections(projects, [item(1, 'task', 'readyToMerge', 1)], false).projects[0].rank).toBe(0)
    expect(projectMergeGroups([item(1, 'chat', 'idle', 1)]).rest).toHaveLength(1)
  })
})

describe('historyCounts', () => {
  it('counts finished apart from resolved and closed', () => {
    const rows = ['finished', 'finished', 'done', 'dropped', 'building'].map((stage) => ({ stage: stage as ChatStage, project: project(1, 'a') }))
    expect(historyCounts(rows)).toEqual({ finished: 2, closed: 2 })
  })
})
