import { useMemo } from 'react'
import type { ChatSummary } from '../chats'
import { STAGE_TONE, waitingLabel } from '../chats'
import { TASK_GROUP_TITLES, projectSpend, stepText, taskGroups } from '../commanderPanel'
import { formatCost } from '../format'
import type { MergeQueueEntry, PlanLimits } from '../protocol'
import { selectLive, selectRecords, selectSummaries, useApp } from '../store'
import { percent, quotaGroups, resetText } from '../screens/SpendLimitsPanel'
import { MergeQueueCard } from './MergeQueueCard'
import { OriginCard } from './OriginCard'
import { StageGlyph } from './StageGlyph'
import { Icon } from '../ui'

export function CommanderPane({ summary }: { summary: ChatSummary }) {
  const summaries = useApp(selectSummaries)
  const records = useApp(selectRecords)
  const mergeQueue = useApp((state) => selectLive(state).mergeQueue)
  const planLimits = useApp((state) => selectLive(state).planLimits)
  const isGeneral = summary.project.kind === 'global'
  const projectID = isGeneral ? null : summary.project.id
  const groups = useMemo(() => taskGroups(summaries.open, projectID), [summaries.open, projectID])
  const queue = useMemo(
    () => mergeQueue
      .filter((entry) => entry.state !== 'merged' && entry.state !== 'removed' && (projectID === null || entry.projectId === projectID))
      .sort((left, right) => left.projectId - right.projectId || left.position - right.position),
    [mergeQueue, projectID],
  )
  const spend = useMemo(() => projectSpend(records, projectID), [records, projectID])
  return (
    <div className="pane">
      <section className="section" aria-label="Tasks">
        <h3>Tasks</h3>
        {groups.length === 0 && <p className="muted-text">No tasks yet.</p>}
        {groups.map((group) => (
          <div key={group.id} className="task-group" role="group" aria-label={TASK_GROUP_TITLES[group.id]}>
            <h4>{TASK_GROUP_TITLES[group.id]}<span className="aside">{group.tasks.length}</span></h4>
            <div className="list-card">
              {group.tasks.map((task) => <TaskRow key={`${task.daemonID}:${task.chat.id}`} task={task} group={group.id} showProject={isGeneral} />)}
            </div>
          </div>
        ))}
      </section>
      <QueueSection entries={queue} />
      {!isGeneral && <OriginCard projectId={summary.project.id} />}
      <SpendSection today={spend.today} week={spend.week} limits={planLimits} />
      <RunAppCard command={summary.project.runCommand} />
    </div>
  )
}

function TaskRow({ task, group, showProject }: { task: ChatSummary; group: string; showProject: boolean }) {
  const openChat = useApp((state) => state.openChat)
  const liveAgents = useApp((state) => selectLive(state).agents)
  const sub = group === 'running' ? stepText(task, { agents: liveAgents } as Parameters<typeof stepText>[1]) : group === 'waiting' ? waitingLabel(task.waitingOn) : null
  const detail = [showProject ? task.project.name : null, task.taskMachine?.name ?? null, sub].filter(Boolean).join(' · ')
  return (
    <button type="button" className="task-row" onClick={() => openChat(task.chat.id, task.daemonID)}>
      <StageGlyph stage={task.stage} />
      <span className="body">
        <span className="main">{task.chat.title || 'New chat'}</span>
        {detail && <span className="sub">{detail}</span>}
      </span>
      <Icon name="chevronRight" size={16} />
      <span className="sr-only">{STAGE_TONE[task.stage]}</span>
    </button>
  )
}

function QueueSection({ entries }: { entries: MergeQueueEntry[] }) {
  if (entries.length === 0) return null
  return <MergeQueueCard entries={entries} />
}

type LimitBarData = { label: string; used: number; reset: string | null }

export function usedLimitGroups(limits: PlanLimits | null): { groups: LimitBarData[][]; reported: number } {
  const reported: LimitBarData[][] = []
  const claude = limits?.claude
  if (claude && !claude.needsSignIn) {
    const group: LimitBarData[] = []
    if (claude.session) group.push({ label: 'Claude 5-hour', used: claude.session.utilization, reset: resetText(claude.session.resetsAt, false) })
    if (claude.week) group.push({ label: 'Claude weekly', used: claude.week.utilization, reset: resetText(claude.week.resetsAt, true) })
    if (group.length > 0) reported.push(group)
  }
  const antigravity = limits?.antigravity
  if (antigravity && !antigravity.needsSignIn && !antigravity.notInstalled) {
    for (const quota of quotaGroups(antigravity.quotas)) {
      const group: LimitBarData[] = []
      if (quota.fiveHour) group.push({ label: `${quota.name} 5-hour`, used: 100 - quota.fiveHour.remaining, reset: resetText(quota.fiveHour.resetsAt, false) })
      if (quota.weekly) group.push({ label: `${quota.name} weekly`, used: 100 - quota.weekly.remaining, reset: resetText(quota.weekly.resetsAt, true) })
      if (group.length > 0) reported.push(group)
    }
  }
  return { groups: reported.filter((group) => group.some((bar) => Math.round(bar.used) > 0)), reported: reported.length }
}

export function SpendSection({ today, week, limits }: { today: number; week: number; limits: PlanLimits | null }) {
  const { groups, reported } = usedLimitGroups(limits)
  const bars = groups.flat()
  return (
    <section className="section" aria-label="Spend">
      <h3>Spend</h3>
      <div className="stats">
        <div className="stat"><span className="value mono">{formatCost(today)}</span><span className="key">Today</span></div>
        <div className="stat"><span className="value mono">{formatCost(week)}</span><span className="key">This week</span></div>
      </div>
      {reported > 0 && bars.length === 0 && <p className="muted-text">No plan usage yet</p>}
      {bars.map((bar) => (
        <div key={bar.label} className="limit-bar" role="meter" aria-label={bar.label} aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.min(Math.max(Math.round(bar.used), 0), 100)}>
          <span className="limit-bar-head"><span>{bar.label}</span><span className="mono">{percent(bar.used)} used</span></span>
          <span className="limit-bar-track"><span className={`limit-bar-fill ${bar.used >= 90 ? 'high' : ''}`} style={{ width: `${Math.min(Math.max(bar.used, 0), 100)}%` }} /></span>
          {bar.reset && <span className="reset">{bar.reset}</span>}
        </div>
      ))}
    </section>
  )
}

export function RunAppCard({ command }: { command: string }) {
  return (
    <div className="list-card" aria-label="Run app">
      <div className="list-row">
        <span className="runner-dot"><span className="fill-idle" /></span>
        <span className="body">
          <span className="main">App runs from the Mac</span>
          <span className="sub mono">{command || 'No run command set'}</span>
        </span>
      </div>
    </div>
  )
}
