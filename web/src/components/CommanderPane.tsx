import type { ChatSummary } from '../chats'
import { STAGE_TONE } from '../chats'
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
  const state = useApp()
  const live = selectLive(state)
  const records = selectRecords(state)
  const isGeneral = summary.project.kind === 'global'
  const projectID = isGeneral ? null : summary.project.id
  const groups = taskGroups(selectSummaries(state).open, projectID)
  const queue = live.mergeQueue
    .filter((entry) => entry.state !== 'merged' && entry.state !== 'removed' && (projectID === null || entry.projectId === projectID))
    .sort((left, right) => left.projectId - right.projectId || left.position - right.position)
  const spend = projectSpend(records, projectID)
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
      <SpendSection today={spend.today} week={spend.week} limits={live.planLimits} />
      <RunAppCard command={summary.project.runCommand} />
    </div>
  )
}

function TaskRow({ task, group, showProject }: { task: ChatSummary; group: string; showProject: boolean }) {
  const openChat = useApp((state) => state.openChat)
  const live = useApp(selectLive)
  const sub = group === 'running' ? stepText(task, live) : null
  return (
    <button type="button" className="task-row" onClick={() => openChat(task.chat.id, task.daemonID)}>
      <StageGlyph stage={task.stage} />
      <span className="body">
        <span className="main">{task.chat.title || 'New chat'}</span>
        {(showProject || sub) && <span className="sub">{[showProject ? task.project.name : null, sub].filter(Boolean).join(' · ')}</span>}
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

function SpendSection({ today, week, limits }: { today: number; week: number; limits: PlanLimits | null }) {
  const claude = limits?.claude
  const bars: Array<{ label: string; used: number; reset: string | null }> = []
  if (claude && !claude.needsSignIn) {
    if (claude.session) bars.push({ label: 'Claude 5-hour', used: claude.session.utilization, reset: resetText(claude.session.resetsAt, false) })
    if (claude.week) bars.push({ label: 'Claude weekly', used: claude.week.utilization, reset: resetText(claude.week.resetsAt, true) })
  }
  const antigravity = limits?.antigravity
  if (antigravity && !antigravity.needsSignIn && !antigravity.notInstalled) {
    for (const group of quotaGroups(antigravity.quotas)) {
      if (group.fiveHour) bars.push({ label: `${group.name} 5-hour`, used: 100 - group.fiveHour.remaining, reset: resetText(group.fiveHour.resetsAt, false) })
      if (group.weekly) bars.push({ label: `${group.name} weekly`, used: 100 - group.weekly.remaining, reset: resetText(group.weekly.resetsAt, true) })
    }
  }
  return (
    <section className="section" aria-label="Spend">
      <h3>Spend</h3>
      <div className="stats">
        <div className="stat"><span className="value mono">{formatCost(today)}</span><span className="key">Today</span></div>
        <div className="stat"><span className="value mono">{formatCost(week)}</span><span className="key">This week</span></div>
      </div>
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
