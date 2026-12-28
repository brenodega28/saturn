import { render, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import type { ChatSummary } from '../src/chats'
import { TaskChatRow } from '../src/components/ProjectRow'
import { TaskPane } from '../src/components/TaskPane'
import type { Chat, Project } from '../src/records'

const project: Project = { id: 1, name: 'saturn', path: '/code/saturn', host: null, isOpen: true, runCommand: '', kind: 'project' }

const chat: Chat = {
  id: 7, projectId: 1, title: 'Migrate the settings screen', status: 'running', closedAt: null, closeReason: null, finishedAt: null, viewedAt: null,
  chatModel: null, chatEffort: null, planMode: null, grillLevel: null, autoMerge: false, kind: 'task', parentChatId: 1, machineDaemonId: null,
  createdAt: new Date(0), updatedAt: new Date(0),
}

function summary(extra: Partial<ChatSummary> = {}): ChatSummary {
  return {
    chat, project, stage: 'building', waitingOn: [], lastActivity: new Date(0), workers: [], providers: [], isUnread: false, costUSD: 0, latestRun: null, hold: null, queueEntry: null, ...extra,
  }
}

describe('machine label on tasks', () => {
  it('shows the task machine name on the row', () => {
    render(<TaskChatRow summary={summary({ taskMachine: { daemonID: 'd2', name: 'macserver' } })} current={false} onOpen={() => {}} />)
    expect(screen.getByText('macserver')).toBeTruthy()
    expect(screen.queryByText('This Mac')).toBeNull()
  })

  it('keeps the usual host on the row when the task has no machine', () => {
    render(<TaskChatRow summary={summary()} current={false} onOpen={() => {}} />)
    expect(screen.getByText('This Mac')).toBeTruthy()
  })

  it('names the machine in the task pane', () => {
    render(<TaskPane summary={summary({ taskMachine: { daemonID: 'd2', name: 'macserver' } })} />)
    expect(screen.getByText('Runs on macserver')).toBeTruthy()
  })

  it('shows no machine in the task pane when absent', () => {
    render(<TaskPane summary={summary()} />)
    expect(screen.queryByText(/^Runs on/)).toBeNull()
  })
})
