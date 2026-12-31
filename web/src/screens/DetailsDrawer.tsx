import { useMemo } from 'react'
import type { ChatSummary } from '../chats'
import { hostTitle, modelTitle, plural, shortTime } from '../format'
import { agentKind, KIND_NAMES } from '../records'
import type { DetailsTab } from '../store'
import { selectCurrent, selectCurrentReview, selectLive, selectRecords, selectSummaries, useApp } from '../store'
import {
  WORKER_LABEL, WORKER_TONE, chatLog, projectAgents, projectStats,
  workerState,
} from '../thread'
import type { ICONS } from '../ui'
import { Avatar, Icon, IconButton, ProjectTile, usePendingAction } from '../ui'
import { CommanderPane } from '../components/CommanderPane'
import { TaskPane } from '../components/TaskPane'

const TABS: Array<{ id: DetailsTab; name: string; icon: keyof typeof ICONS }> = [
  { id: 'task', name: 'Task', icon: 'task' }, { id: 'project', name: 'Project', icon: 'project' }, { id: 'log', name: 'Log', icon: 'log' },
]

export function DetailsDrawer() {
  const summary = useApp(selectCurrent)
  const detailsTab = useApp((state) => state.detailsTab)
  const setDetailsTab = useApp((state) => state.setDetailsTab)
  const setDrawer = useApp((state) => state.setDrawer)
  const tab = TABS.find((candidate) => candidate.id === detailsTab) ?? TABS[0]
  return (
    <aside className="drawer right" aria-label="Chat details">
      <div className="details-header">
        <div className="tabs" role="tablist" aria-label="Details">
          {TABS.map((candidate) => (
            <button key={candidate.id} type="button" role="tab" className="tab" aria-selected={candidate.id === tab.id} aria-label={candidate.name}
              aria-controls="details-panel" onClick={() => setDetailsTab(candidate.id)}>
              <Icon name={candidate.icon} size={19} />
            </button>
          ))}
        </div>
        <h2 className="details-name">{tab.name}</h2>
        <IconButton label="Close details" icon="close" className="muted close-drawer" onClick={() => setDrawer('none')} />
      </div>
      <div className="details-body" id="details-panel" role="tabpanel" aria-label={tab.name}>
        {!summary && <p className="muted-text">Open a chat to see its details.</p>}
        {summary && tab.id === 'task' && (summary.chat.kind === 'task' ? <TaskPane summary={summary} /> : <CommanderPane summary={summary} />)}
        {summary && tab.id === 'project' && <ProjectPane summary={summary} />}
        {summary && tab.id === 'log' && <LogPane summary={summary} />}
      </div>
      {summary && tab.id === 'task' && summary.chat.kind === 'task' && <TaskFooter summary={summary} />}
    </aside>
  )
}

function TaskFooter({ summary }: { summary: ChatSummary }) {
  const review = useApp((state) => selectCurrentReview(state, summary))
  const runAction = useApp((state) => state.run)
  const showNotice = useApp((state) => state.showNotice)
  const setReviewing = useApp((state) => state.setReviewing)
  const run = summary.latestRun
  const [runPending, busy] = usePendingAction()
  const canPush = run !== null && run.status === 'succeeded' && run.deliveryBranch !== null && !run.pushedAt
  const push = async () => {
    if (!run) return
    const result = await runPending(() => runAction((commands) => commands.push(run.id), 'Couldn’t push the branch'))
    if (result !== undefined) showNotice(typeof result === 'string' && result ? result : 'Pushed.')
  }
  return (
    <div className="details-footer">
      <button type="button" className="button primary grow" disabled={!run || (!review && !run.filesChanged && !run.deliveryBranch)} onClick={() => setReviewing(true)}>
        Review changes
      </button>
      <button type="button" className="button" disabled={!canPush || busy} aria-busy={busy} onClick={push}>{run?.pushedAt ? 'Pushed' : 'Push'}</button>
    </div>
  )
}

function ProjectPane({ summary }: { summary: ChatSummary }) {
  const records = useApp(selectRecords)
  const summaries = useApp(selectSummaries)
  const liveAgents = useApp((state) => selectLive(state).agents)
  const agyModels = useApp((state) => selectLive(state).agyModels)
  const claudeModelVersions = useApp((state) => selectLive(state).claudeModelVersions)
  const project = summary.project
  const stats = projectStats(summaries, records, { agents: liveAgents }, project.id)
  const agents = projectAgents(records, project.id)
  const chats = [...summaries.open, ...summaries.closed].filter((candidate) => candidate.project.id === project.id)
  const runs = records.runs.filter((run) => run.projectId === project.id)
  const last = chats.reduce<Date | null>((latest, candidate) => (!latest || candidate.lastActivity > latest ? candidate.lastActivity : latest), null)
  const merged = runs.filter((run) => run.mergedAt).length
  return (
    <div className="pane" style={{ gap: 20 }}>
      <div className="identity">
        <ProjectTile name={project.name} size={44} />
        <div className="body">
          <span className="name">{project.name}</span>
          <span className="where">{hostTitle(project.host)} · <span className="mono" style={{ fontSize: 12 }}>{project.path}</span></span>
        </div>
      </div>
      <section className="section" aria-label="Summary">
        <h3>Summary{last && <span className="end aside">last activity {shortTime(last)}</span>}</h3>
        <p className="summary-text">
          {plural(chats.length, 'chat')} and {plural(runs.length, 'run')} in this project{merged > 0 ? `, ${merged} merged` : ''}.
          {project.runCommand ? ` The app runs with ${project.runCommand}.` : ''}
        </p>
      </section>
      <div className="stats">
        <Stat value={stats.active} label="Active chats" />
        <Stat value={stats.workersRunning} label="Workers running" tone="build" />
        <Stat value={stats.needsYou} label="Needs you" tone="need" />
      </div>
      <section className="section" aria-label="Agents" style={{ gap: 4 }}>
        <h3>Agents<span className="aside">{agents.length}</span></h3>
        {agents.length === 0 && <p className="muted-text">No agents yet.</p>}
        {agents.map((agent) => {
          const worker = workerState(agent, { agents: liveAgents })
          const tone = WORKER_TONE[worker]
          return (
            <div key={agent.id} className="person" style={{ minHeight: 52 }}>
              <Avatar kind={agentKind(agent)} name={agent.name} size={36} busy={worker === 'working'} />
              <span className="body">
                <span className="name" style={{ fontWeight: 600 }}>{agent.name}</span>
                <span className="sub">{modelTitle(agent.model, agyModels, claudeModelVersions)} · {KIND_NAMES[agentKind(agent)]}</span>
              </span>
              <span className={`state tone-${tone}`}><span className={`fill-${tone}`} aria-hidden="true" />{WORKER_LABEL[worker]}</span>
            </div>
          )
        })}
      </section>
    </div>
  )
}

function Stat({ value, label, tone }: { value: number; label: string; tone?: string }) {
  return (
    <div className="stat">
      <span className={`value ${tone ? `tone-${tone}` : ''}`}>{value}</span>
      <span className="key">{label}</span>
    </div>
  )
}

const TAG_TONES: Record<string, [string, string]> = {
  need: ['var(--needBg)', 'var(--need)'], stuck: ['var(--stuckBg)', 'var(--stuck)'], build: ['var(--buildBg)', 'var(--build)'],
  review: ['var(--reviewBg)', 'var(--review)'], done: ['var(--doneBg)', 'var(--done)'], idle: ['var(--fill)', 'var(--text2)'],
}

function LogPane({ summary }: { summary: ChatSummary }) {
  const records = useApp(selectRecords)
  const liveAgents = useApp((state) => selectLive(state).agents)
  const entries = useMemo(() => chatLog(records, summary, { agents: liveAgents }), [records, summary, liveAgents])
  return (
    <ol className="timeline" role="log" aria-label="Chat progress">
      {entries.map((entry) => {
        const [background, color] = TAG_TONES[entry.tone] ?? TAG_TONES.idle
        return (
          <li key={entry.id}>
            <span className="rail" aria-hidden="true" />
            <Avatar kind={entry.kind} name={entry.who} size={27} busy={entry.busy} />
            <span className="body">
              <span className="top">
                <span className="who">{entry.who}</span>
                <span className="tag" style={{ background, color }}>{entry.tag}</span>
                <time className="time" dateTime={entry.at.toISOString()}>{shortTime(entry.at)}</time>
              </span>
              <span className="text">{entry.text}</span>
            </span>
          </li>
        )
      })}
    </ol>
  )
}
