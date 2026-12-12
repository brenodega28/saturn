import { useState } from 'react'
import type { ChatSummary } from '../chats'
import { STAGE_TITLES, needsAttention } from '../chats'
import type { MachineProjectEntry } from '../fleet'
import { chatKey, projectSubtitle } from '../fleet'
import { formatCost, plural, shortTime } from '../format'
import { MERGE_QUEUE_STATE_TITLES, MERGE_QUEUE_STATE_TONE } from '../protocol'
import { agentKind } from '../records'
import type { Agent } from '../records'
import { isSameChat, selectSession, useApp } from '../store'
import { Avatar, Icon } from '../ui'
import { StageGlyph } from './StageGlyph'

interface ProjectRowProps {
  entry: MachineProjectEntry
  open: boolean
  current: ChatSummary | null
  onToggle: () => void
  onOpenCommander: () => void
  onNewChat: () => void
  onOpenChat: (summary: ChatSummary) => void
}

export function ProjectRow({ entry, open, current, onToggle, onOpenCommander, onNewChat, onOpenChat }: ProjectRowProps) {
  const { project, needsYouCount, runningCount } = entry
  const subtitle = projectSubtitle(entry)
  const remote = !entry.primary || !!project.host
  const label = `${project.name}, ${subtitle}${needsYouCount ? `, ${needsYouCount} need you` : ''}${runningCount ? `, ${runningCount} running` : ''}`
  return (
    <div className={`project ${entry.offline ? 'offline' : ''}`}>
      <div className={`project-row ${entry.commander && isSameChat(current, entry.commander) ? 'current' : ''}`}>
        <button type="button" className="project-open hover" aria-label={label} onClick={onOpenCommander}>
          <span className="global-glyph" aria-hidden="true"><Icon name="sparkles" size={14} /></span>
          <span className="project-text" aria-hidden="true">
            <span className="project-name">{project.name}</span>
            <span className="project-sub"><Icon name={remote ? 'server' : 'laptop'} size={11} /><span>{subtitle}</span></span>
          </span>
          {needsYouCount > 0 && <span className="pill need" aria-hidden="true">{needsYouCount}</span>}
          {runningCount > 0 && <span className="pill run" aria-hidden="true">{runningCount}</span>}
        </button>
        <button type="button" className="project-chevron hover" aria-expanded={open} aria-label={`${open ? 'Collapse' : 'Expand'} ${project.name}`} onClick={onToggle}>
          <Icon name="chevronDown" size={15} stroke={2.2} />
        </button>
      </div>
      {open && (
        <ul className="task-list" aria-label={`${project.name} chats`}>
          {entry.chats.map((summary) => (
            <li key={chatKey(summary)}><TaskChatRow summary={summary} current={isSameChat(current, summary)} onOpen={() => onOpenChat(summary)} /></li>
          ))}
          {entry.chats.length === 0 && (
            <li className="no-active">No active chats · <button type="button" className="link-button" disabled={entry.offline} onClick={onNewChat}>New chat</button></li>
          )}
        </ul>
      )}
    </div>
  )
}

export function TaskChatRow({ summary, current, onOpen }: { summary: ChatSummary; current: boolean; onOpen: () => void }) {
  const busy = summary.stage === 'building' || summary.stage === 'inReview'
  const crew = ['finished', 'done', 'dropped'].includes(summary.stage) ? [] : summary.workers.slice(0, 3)
  const classes = ['chat-row', 'hover', needsAttention(summary.stage) ? 'attention' : '', summary.isUnread ? 'unread' : ''].join(' ')
  const queueState = summary.queueEntry ? MERGE_QUEUE_STATE_TITLES[summary.queueEntry.state] : null
  return (
    <div className="task-chat">
      <button type="button" className={classes} aria-current={current ? 'page' : undefined} onClick={onOpen}
        aria-label={`${summary.chat.title}, ${queueState ?? STAGE_TITLES[summary.stage]}, ${summary.project.name}${summary.isUnread ? ', unread' : ''}`}>
        <StageGlyph stage={summary.stage} />
        <span className="body" aria-hidden="true">
          <span className="top">
            <span className="name">{summary.chat.title || 'New chat'}</span>
            <span className="time">{shortTime(summary.lastActivity)}</span>
          </span>
          <span className="meta">
            {queueState && summary.queueEntry && <span className="queue-state" style={{ color: `var(--${MERGE_QUEUE_STATE_TONE[summary.queueEntry.state]})` }}>{queueState}</span>}
            {queueState && <span className="dim">·</span>}
            {summary.costUSD > 0 && <span className="mono">{formatCost(summary.costUSD)}</span>}
            {summary.costUSD > 0 && <span className="dim">·</span>}
            <span className="host">{summary.machine ?? summary.project.host ?? 'This Mac'}</span>
            {crew.length > 0 && (
              <span className="crew">
                {crew.map((agent) => <span key={agent.id}><Avatar kind={agentKind(agent)} name={agent.name} size={18} busy={busy} /></span>)}
              </span>
            )}
          </span>
        </span>
      </button>
      {summary.workers.length > 0 && <SubtaskDisclosure workers={summary.workers} daemonID={summary.daemonID} />}
    </div>
  )
}

function workerStatus(agent: Agent, running: boolean, queued: boolean): { label: string; done: boolean } {
  if (agent.status === 'failed') return { label: 'Failed', done: false }
  if (running || agent.status === 'working') return { label: 'Running', done: false }
  if (queued) return { label: 'Queued', done: false }
  return { label: 'Done', done: true }
}

function SubtaskDisclosure({ workers, daemonID }: { workers: Agent[]; daemonID?: string }) {
  const [open, setOpen] = useState(false)
  const live = useApp((state) => {
    const session = selectSession(state, daemonID)
    return session && !session.primary ? session.live.agents : state.live.agents
  })
  const statuses = workers.map((agent) => workerStatus(agent, live.get(agent.id)?.isRunning ?? false, live.get(agent.id)?.isQueued ?? false))
  const done = statuses.filter((status) => status.done).length
  return (
    <div className="subtasks">
      <button type="button" className="subtask-toggle hover" aria-expanded={open} onClick={() => setOpen(!open)}>
        <Icon name="chevronDown" size={12} stroke={2.4} />
        <span>{plural(workers.length, 'subtask')} · {done} done</span>
      </button>
      {open && (
        <ul className="subtask-list">
          {workers.map((agent, index) => (
            <li key={agent.id} className={statuses[index].done ? 'done' : ''}>
              <Avatar kind={agentKind(agent)} name={agent.name} size={18} />
              <span className="name">{agent.task || agent.name}</span>
              <span className="status">{statuses[index].label}</span>
            </li>
          ))}
        </ul>
      )}
    </div>
  )
}
