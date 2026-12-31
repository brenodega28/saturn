import { memo, useState } from 'react'
import type { ReactNode } from 'react'
import type { ChatSummary } from '../chats'
import { majorProgressLabel, needsAttention, stageLabel, STAGE_TITLES, STAGE_TONE } from '../chats'
import { WaitingBadge } from './WaitingBadge'
import type { MachineProjectEntry } from '../fleet'
import { chatKey, projectSubtitle } from '../fleet'
import { formatCost, plural, shortTime } from '../format'
import { MERGE_QUEUE_STATE_TITLES, MERGE_QUEUE_STATE_TONE } from '../protocol'
import { agentKind } from '../records'
import type { Agent } from '../records'
import { isSameChat, selectSession, useApp } from '../store'
import { Avatar, Icon } from '../ui'
import { ProviderBadges } from './ProviderBadge'
import { StageGlyph } from './StageGlyph'

interface ProjectRowProps {
  entry: MachineProjectEntry
  open: boolean
  current: ChatSummary | null
  onToggle: (entry: MachineProjectEntry) => void
  onOpenCommander: (entry: MachineProjectEntry) => void
  onOpenChat: (summary: ChatSummary) => void
}

function ProjectRowView({ entry, open, current, onToggle, onOpenCommander, onOpenChat }: ProjectRowProps) {
  const { project, needsYouCount, runningCount, queuedCount } = entry
  const subtitle = projectSubtitle(entry)
  const remote = !entry.primary || !!project.host
  const empty = entry.chats.length + entry.queued.length + entry.ready.length === 0
  const openRow = (summary: ChatSummary) => (
    <li key={chatKey(summary)}>
      <TaskChatRow summary={summary} current={isSameChat(current, summary)} onOpen={onOpenChat} onOpenChild={onOpenChat} currentChat={current} />
    </li>
  )
  const label = `${project.name}, ${subtitle}${needsYouCount ? `, ${needsYouCount} need you` : ''}${runningCount ? `, ${runningCount} running` : ''}`
  return (
    <div className={`project ${entry.offline ? 'offline' : ''}`}>
      <div className={`project-row ${entry.commander && isSameChat(current, entry.commander) ? 'current' : ''}`}>
        <button type="button" className="project-open hover" aria-label={label} onClick={() => onOpenCommander(entry)}>
          <span className="global-glyph" aria-hidden="true">
            <Icon name="sparkles" size={14} />
            {needsYouCount > 0 && <span className="glyph-badge need" aria-hidden="true">{needsYouCount}</span>}
            {needsYouCount === 0 && runningCount > 0 && <span className="glyph-badge run" aria-hidden="true">{runningCount}</span>}
          </span>
          <span className="project-text" aria-hidden="true">
            <span className="project-name">{project.name}</span>
            <span className="project-sub"><Icon name={remote ? 'server' : 'laptop'} size={11} /><span>{subtitle}</span></span>
          </span>
          {!open && queuedCount > 0 && <MergeBadge count={queuedCount} />}
        </button>
        <button type="button" className="project-chevron hover" aria-expanded={open} aria-label={`${open ? 'Collapse' : 'Expand'} ${project.name}`} onClick={() => onToggle(entry)}>
          <Icon name="chevronDown" size={15} stroke={2.2} />
        </button>
      </div>
      {open && (
        <ul className="task-list" aria-label={`${project.name} chats`}>
          {entry.queued.length > 0 && <MergeSubGroup title="Merge queue" summaries={entry.queued} project={project.name} renderRow={openRow} />}
          {entry.ready.length > 0 && <MergeSubGroup title="Ready to merge" summaries={entry.ready} project={project.name} renderRow={openRow} />}
          {entry.chats.map(openRow)}
          {empty && (
            <li className="no-active">No active task · <button type="button" className="link-button" disabled={entry.offline} onClick={() => onOpenCommander(entry)}>Chat with Commander</button></li>
          )}
        </ul>
      )}
    </div>
  )
}

function sameSummaryList(left: ChatSummary[], right: ChatSummary[]): boolean {
  if (left === right) return true
  if (left.length !== right.length) return false
  for (let index = 0; index < left.length; index++) {
    if (left[index] !== right[index]) return false
  }
  return true
}

function sameProjectEntry(left: MachineProjectEntry, right: MachineProjectEntry): boolean {
  if (left === right) return true
  return (
    left.daemonID === right.daemonID &&
    left.machine === right.machine &&
    left.primary === right.primary &&
    left.offline === right.offline &&
    left.project === right.project &&
    left.commander === right.commander &&
    left.needsYouCount === right.needsYouCount &&
    left.runningCount === right.runningCount &&
    left.queuedCount === right.queuedCount &&
    left.rank === right.rank &&
    left.lastActivity.getTime() === right.lastActivity.getTime() &&
    sameSummaryList(left.queued, right.queued) &&
    sameSummaryList(left.ready, right.ready) &&
    sameSummaryList(left.chats, right.chats)
  )
}

function sameProjectRowProps(prev: ProjectRowProps, next: ProjectRowProps): boolean {
  return (
    prev.open === next.open &&
    prev.current === next.current &&
    prev.onToggle === next.onToggle &&
    prev.onOpenCommander === next.onOpenCommander &&
    prev.onOpenChat === next.onOpenChat &&
    sameProjectEntry(prev.entry, next.entry)
  )
}

export const ProjectRow = memo(ProjectRowView, sameProjectRowProps)

const MERGE_GLYPH = 'M6 4a2 2 0 1 0 0 4a2 2 0 1 0 0-4M6 16a2 2 0 1 0 0 4a2 2 0 1 0 0-4M6 8v8M18 12a2 2 0 1 0 0 4a2 2 0 1 0 0-4M6 8c0 4 12 0 12 4'

function MergeBadge({ count }: { count: number }) {
  return (
    <span className="pill merge" role="img" aria-label={`${plural(count, 'task')} in the merge queue`}>
      <svg width={11} height={11} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2.2} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={MERGE_GLYPH} /></svg>
      {count}
    </span>
  )
}

interface MergeSubGroupProps {
  title: string
  project: string
  summaries: ChatSummary[]
  renderRow: (summary: ChatSummary) => ReactNode
}

function MergeSubGroup({ title, project, summaries, renderRow }: MergeSubGroupProps) {
  return (
    <li className="merge-subgroup">
      <section aria-label={`${project} ${title}`}>
        <h4 className="subgroup-head">{title}<span className="count">{summaries.length}</span></h4>
        <ul className="group-list">{summaries.map(renderRow)}</ul>
      </section>
    </li>
  )
}

interface TaskChatRowProps {
  summary: ChatSummary
  current: boolean
  onOpen: (summary: ChatSummary) => void
  onOpenChild?: (summary: ChatSummary) => void
  currentChat?: ChatSummary | null
}

function TaskChatRowView({ summary, current, onOpen, onOpenChild, currentChat = null }: TaskChatRowProps) {
  const busy = summary.stage === 'building' || summary.stage === 'inReview'
  const crew = ['finished', 'done', 'dropped'].includes(summary.stage) ? [] : summary.workers.slice(0, 3)
  const classes = ['chat-row', 'hover', needsAttention(summary.stage) ? 'attention' : '', summary.isUnread ? 'unread' : ''].join(' ')
  const queueState = summary.queueEntry ? MERGE_QUEUE_STATE_TITLES[summary.queueEntry.state] : null
  return (
    <div className="task-chat">
      <button type="button" className={classes} aria-current={current ? 'page' : undefined} onClick={() => onOpen(summary)}
        aria-label={`${summary.chat.title}, ${queueState ?? stageLabel(summary.stage, summary.waitingOn)}, ${summary.project.name}${summary.isUnread ? ', unread' : ''}`}>
        <StageGlyph stage={summary.stage} />
        <span className="body" aria-hidden="true">
          <span className="top">
            <span className="name">{summary.chat.title || 'New chat'}</span>
            <span className="time">{shortTime(summary.lastActivity)}</span>
          </span>
          <span className="meta">
            {summary.majorTask && <span className={`pill major-stage bg-${STAGE_TONE[summary.stage]} tone-${STAGE_TONE[summary.stage]}`}>{STAGE_TITLES[summary.stage]}</span>}
            {summary.majorTask && <span className="major-progress">{majorProgressLabel(summary.majorTask)}</span>}
            {summary.majorTask && <span className="dim">·</span>}
            <WaitingBadge summary={summary} />
            {summary.stage === 'waiting' && <span className="dim">·</span>}
            {queueState && summary.queueEntry &&<span className="queue-state" style={{ color: `var(--${MERGE_QUEUE_STATE_TONE[summary.queueEntry.state]})` }}>{queueState}</span>}
            {queueState && <span className="dim">·</span>}
            {summary.costUSD > 0 && <span className="mono">{formatCost(summary.costUSD)}</span>}
            {summary.costUSD > 0 && <span className="dim">·</span>}
            <span className="host">{summary.taskMachine?.name ?? summary.machine ?? summary.project.host ?? 'This Mac'}</span>
            {summary.chat.kind === 'task' && <ProviderBadges providers={summary.providers} />}
            {crew.length > 0 && (
              <span className="crew">
                {crew.map((agent) => <span key={agent.id}><Avatar kind={agentKind(agent)} name={agent.name} size={18} busy={busy} /></span>)}
              </span>
            )}
          </span>
        </span>
      </button>
      {summary.majorTask && summary.majorTask.children.length > 0 && onOpenChild && (
        <MajorTaskChildren group={summary.majorTask} currentChat={currentChat} onOpenChild={onOpenChild} />
      )}
      {summary.workers.length > 0 && <SubtaskDisclosure workers={summary.workers} daemonID={summary.daemonID} />}
    </div>
  )
}

export const TaskChatRow = memo(TaskChatRowView)

function MajorTaskChildren({ group, currentChat, onOpenChild }: { group: NonNullable<ChatSummary['majorTask']>; currentChat: ChatSummary | null; onOpenChild: (summary: ChatSummary) => void }) {
  const [open, setOpen] = useState(false)
  return (
    <div className="major-children">
      <button type="button" className="subtask-toggle hover" aria-expanded={open} onClick={() => setOpen(!open)}>
        <Icon name="chevronDown" size={12} stroke={2.4} />
        <span>{plural(group.children.length, 'task')} · {majorProgressLabel(group)}</span>
      </button>
      {open && (
        <ul className="major-child-list" aria-label="Tasks in this major task">
          {group.children.map((child) => (
            <li key={chatKey(child)}><TaskChatRow summary={child} current={isSameChat(currentChat, child)} onOpen={onOpenChild} /></li>
          ))}
        </ul>
      )}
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
