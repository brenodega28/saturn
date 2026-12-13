import { describe, expect, it } from 'vitest'
import type { ChatMessage, Records, Run } from '../src/records'
import { chatThread } from '../src/thread'

const at = (minute: number) => new Date(Date.UTC(2026, 11, 10, 10, minute))

function message(id: number, kind: string, minute: number, text = `m${id}`): ChatMessage {
  return {
    id, projectId: 1, taskId: 1, kind, text, title: null, status: 'open', runId: null, createdAt: at(minute),
    permissionRequestId: null, permissionStatus: null, capability: null,
  }
}

function records(messages: ChatMessage[], runs: Run[] = []): Records {
  return { projects: [], chats: [], runs, agents: [], messages, requests: [], steps: [], usage: [], pins: [], evidence: [] }
}

const ids = (list: ChatMessage[]) => chatThread(records(list), 1).map((item) => item.id)

describe('chatThread holds cards until the Commander replies', () => {
  it('shows the reply first and the spec card right below it', () => {
    expect(ids([message(1, 'user', 1), message(2, 'specDraft', 2, '{"criteria":1,"version":1}'), message(3, 'agent', 3)])).toEqual(['m-1', 'm-3', 'm-2'])
  })

  it('places two spec cards below the reply in draft order', () => {
    const thread = chatThread(records([
      message(1, 'user', 1), message(2, 'specDraft', 2), message(3, 'specDraft', 2.5), message(4, 'proposal', 2.7), message(5, 'agent', 3), message(6, 'user', 4),
    ]), 1)
    expect(thread.map((item) => item.id)).toEqual(['m-1', 'm-5', 'm-2', 'm-3', 'm-4', 'm-6'])
    expect(thread[2].at).toEqual(at(3))
  })

  it('keeps a card at its own time when no reply follows', () => {
    const run = { id: 9, taskId: 1, startedAt: at(2.5) } as Run
    expect(ids([message(1, 'user', 1), message(2, 'specDraft', 2), message(3, 'user', 3)])).toEqual(['m-1', 'm-2', 'm-3'])
    expect(chatThread(records([message(1, 'user', 1), message(2, 'specDraft', 2)], [run]), 1).map((item) => item.id)).toEqual(['m-1', 'm-2'])
    expect(ids([message(1, 'user', 1), message(2, 'proposal', 2)])).toEqual(['m-1', 'm-2'])
  })

  it('reads the brief and criteria texts, and leaves them out for old cards', () => {
    const fresh = chatThread(records([message(1, 'specDraft', 1, '{"brief":"Add a menu.","criteria":2,"criteriaText":["Opens","Closes"],"version":1}')]), 1)[0]
    const old = chatThread(records([message(1, 'specDraft', 1, '{"criteria":2,"version":1}')]), 1)[0]
    expect(fresh.type === 'spec' && fresh.info).toMatchObject({ brief: 'Add a menu.', criteriaText: ['Opens', 'Closes'] })
    expect(old.type === 'spec' && old.info).toEqual({ version: 1, criteria: 2, url: undefined, brief: undefined, criteriaText: undefined })
  })
})
