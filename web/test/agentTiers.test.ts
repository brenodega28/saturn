import { describe, expect, it } from 'vitest'
import { ownerKind, ownerTitle } from '../src/chats'
import type { Chat, Project } from '../src/records'
import { agentKind, guessKind, KIND_NAMES, ownsChat, runWorkflow, toChatMessage } from '../src/records'
import { faceFor } from '../src/ui'

const project = { id: 1, kind: 'project' } as Project
const global = { id: 2, kind: 'global' } as Project
const chat = (kind: 'chat' | 'task') => ({ id: 3, kind } as Chat)

describe('agent tiers', () => {
  it('reads the new roles and the old lead ids as aliases', () => {
    expect(['general', 'commander', 'pilot', 'builder', 'checker'].map((role) => agentKind({ role }))).toEqual(['general', 'commander', 'pilot', 'builder', 'checker'])
    expect(agentKind({ role: 'lead' })).toBe('pilot')
    expect(agentKind({ role: 'global-lead' })).toBe('general')
    expect(guessKind('tech-lead')).toBe('pilot')
    expect(guessKind('qa-engineer')).toBe('checker')
    expect(KIND_NAMES.commander).toBe('Commander')
    expect(ownsChat('pilot') && !ownsChat('builder')).toBe(true)
    expect(faceFor('general')).toBe('commander')
  })

  it('names the chat owner by chat kind', () => {
    expect(ownerKind({ chat: chat('chat'), project })).toBe('commander')
    expect(ownerTitle({ chat: chat('task'), project })).toBe('Pilot')
    expect(ownerTitle({ chat: chat('chat'), project: global })).toBe('General')
  })

  it('reads old agent replies and workflow steps', () => {
    expect(toChatMessage({ rowid: 1, projectId: 1, taskId: 3, kind: 'lead', text: 'Hi', createdAt: '2026-11-25 15:00:00.000' }).kind).toBe('agent')
    const workflow = runWorkflow({ workflowSnapshot: 'name: Old\nsteps:\n  - id: plan\n    agent: lead\n  - id: review\n    agent: pilot\n' })
    expect(workflow?.steps.map((step) => step.agent)).toEqual(['pilot', 'pilot'])
  })
})
