import { describe, expect, it } from 'vitest'
import type { ChatStage, SidebarItem } from '../src/chats'
import { combinedMajorStage, majorProgressLabel, nestUnderMajorTasks, projectSections } from '../src/chats'
import type { Chat, Project } from '../src/records'

const project = { id: 1, name: 'alpha', path: '/code/alpha', host: null, isOpen: true, runCommand: '', kind: 'project' } as Project
const at = (minutes: number) => new Date(Date.UTC(2026, 11, 10, 9, minutes))

function item(id: number, stage: ChatStage, extra: Partial<Chat> = {}, closedChildCount?: number): SidebarItem {
  const chat = { id, projectId: 1, title: `task ${id}`, kind: 'task', closedAt: null, ...extra } as Chat
  return { chat, stage, lastActivity: at(id), ...(closedChildCount !== undefined ? { closedChildCount } : {}) }
}

const major = (stage: ChatStage = 'idle', closed?: number) => item(10, stage, { isMajorTask: true }, closed)
const child = (id: number, stage: ChatStage) => item(id, stage, { majorTaskId: 10 })

describe('nestUnderMajorTasks', () => {
  it('lists children under their major task and not on their own', () => {
    const nested = nestUnderMajorTasks([child(12, 'building'), major(), child(11, 'idle'), item(20, 'idle')])
    expect(nested.map((entry) => entry.chat.id)).toEqual([10, 20])
    expect(nested[0].majorTask?.children.map((entry) => entry.chat.id)).toEqual([11, 12])
  })

  it('counts finished children as merged and labels the progress', () => {
    const [row] = nestUnderMajorTasks([major(), child(11, 'finished'), child(12, 'finished'), child(13, 'building')])
    expect(row.majorTask).toMatchObject({ resolved: 2, total: 3 })
    expect(majorProgressLabel(row.majorTask!)).toBe('2/3 merged')
  })

  it('counts closed children in the progress', () => {
    const [row] = nestUnderMajorTasks([major('idle', 2), child(13, 'building')])
    expect(row.majorTask).toMatchObject({ resolved: 2, total: 3 })
    expect(row.stage).toBe('building')
  })

  it('takes the stage of the child that needs the most attention', () => {
    const stages = (...list: ChatStage[]) => nestUnderMajorTasks([major(), ...list.map((stage, index) => child(11 + index, stage))])[0].stage
    expect(stages('building', 'stuck', 'needsYou')).toBe('stuck')
    expect(stages('building', 'needsYou', 'readyToMerge')).toBe('needsYou')
    expect(stages('building', 'readyToMerge', 'idle')).toBe('readyToMerge')
    expect(stages('inReview', 'idle', 'finished')).toBe('inReview')
    expect(stages('waiting', 'idle', 'finished')).toBe('waiting')
    expect(stages('finished', 'finished')).toBe('finished')
  })

  it('is finished only when every child, open or closed, is', () => {
    expect(combinedMajorStage([], true)).toBe('finished')
    expect(combinedMajorStage(['finished'], false)).toBe('finished')
    expect(combinedMajorStage(['finished', 'idle'], true)).toBe('idle')
  })

  it('keeps the major task stage when it has no children', () => {
    const [row] = nestUnderMajorTasks([major('needsYou')])
    expect(row.stage).toBe('needsYou')
    expect(row.majorTask).toMatchObject({ resolved: 0, total: 0 })
  })

  it('lists a child normally when its major task is absent', () => {
    const nested = nestUnderMajorTasks([child(11, 'building'), item(20, 'idle')])
    expect(nested.map((entry) => entry.chat.id)).toEqual([11, 20])
    expect(nested.every((entry) => entry.majorTask === undefined)).toBe(true)
  })

  it('leaves ordinary tasks untouched', () => {
    const items = [item(20, 'idle'), item(21, 'building')]
    expect(nestUnderMajorTasks(items)).toEqual(items)
  })
})

describe('projectSections with a major task', () => {
  it('sits the major task in the group of its combined stage and hides its children', () => {
    const items = [major(), child(11, 'needsYou'), child(12, 'building'), item(20, 'building')]
    const { projects, needsYouTotal } = projectSections([project], items, false)
    expect(projects[0].chats.map((entry) => entry.chat.id)).toEqual([10, 20])
    expect(projects[0].chats[0].stage).toBe('needsYou')
    expect(needsYouTotal).toBe(1)
  })

  it('moves a ready-to-merge major task into the ready group', () => {
    const items = [major(), child(11, 'readyToMerge'), child(12, 'building')]
    const entry = projectSections([project], items, false).projects[0]
    expect(entry.ready.map((row) => row.chat.id)).toEqual([10])
    expect(entry.chats).toEqual([])
  })
})
