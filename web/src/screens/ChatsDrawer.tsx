import { useMemo, useState } from 'react'
import type { ChatGroup, ChatSummary } from '../chats'
import type { CommanderBadge } from '../chats'
import { GROUP_TITLES, GROUPS, STAGE_TITLES, STAGE_TONE, filterChats, generalChat, groupChats, commanderBadge, needsAttention, visibleProjects, withoutGlobal } from '../chats'
import { formatCost, hostTitle, shortTime } from '../format'
import { machineRow } from '../health'
import { agentKind } from '../records'
import { MERGE_QUEUE_STATE_TITLES, MERGE_QUEUE_STATE_TONE } from '../protocol'
import { selectCurrent, selectRecords, selectSummaries, useApp } from '../store'
import { Avatar, Icon, IconButton, ProjectTile } from '../ui'
import { SpendLimitsPanel, replicaMonthSpend, replicaWeekSpend } from './SpendLimitsPanel'

export function ChatsDrawer({ onNewChat }: { onNewChat: () => void }) {
  const state = useApp()
  const summaries = selectSummaries(state)
  const records = selectRecords(state)
  const projects = visibleProjects(records)
  const global = generalChat(records)
  const current = selectCurrent(state)
  const groups = useMemo(() => {
    const open = groupChats(filterChats(withoutGlobal(summaries.open), state.projectFilter, state.search))
    open.finished = [...open.finished, ...filterChats(withoutGlobal(summaries.closed), state.projectFilter, state.search)]
    return open
  }, [summaries, state.projectFilter, state.search])
  const [expanded, setExpanded] = useState<Record<ChatGroup, boolean>>({ mergeQueue: true, readyToMerge: true, needsYou: true, inProgress: true, notStarted: true, finished: false })
  const total = GROUPS.reduce((count, group) => count + groups[group].length, 0)
  const searching = state.search.trim().length > 0
  return (
    <nav className="drawer left" aria-label="Chats">
      <div className="drawer-header">
        <h2 className="drawer-title">Chats</h2>
        <IconButton label="New chat" icon="plus" onClick={onNewChat} />
        <IconButton label="Close chats" icon="close" className="muted close-drawer" onClick={() => state.setDrawer('none')} />
      </div>
      <div className="drawer-tools">
        <label className="search">
          <Icon name="search" size={17} />
          <input type="search" placeholder="Search" aria-label="Search chats and projects" value={state.search} onChange={(event) => state.setSearch(event.target.value)} />
        </label>
        {projects.length > 1 && (
          <div className="chips" role="group" aria-label="Filter by project">
            <button type="button" className="chip" aria-pressed={state.projectFilter === null} onClick={() => state.setProjectFilter(null)}>All projects</button>
            {projects.map((project) => (
              <button key={project.id} type="button" className="chip" aria-pressed={state.projectFilter === project.id}
                onClick={() => state.setProjectFilter(state.projectFilter === project.id ? null : project.id)}>
                <ProjectTile name={project.name} />{project.name}
              </button>
            ))}
          </div>
        )}
      </div>
      <div className="drawer-body">
        <MachinesSection />
        <GeneralRow badge={global ? commanderBadge(records, global) : 'none'} current={current !== null && current.chat.id === global?.id} />
        {total === 0 && (
          <p className="drawer-empty">{searching || state.projectFilter !== null ? 'No chats match.' : 'No chats yet. Start one with the + button.'}</p>
        )}
        {GROUPS.map((group) => {
          const items = groups[group]
          if (group === 'mergeQueue' && items.length === 0) return null
          const isOpen = expanded[group] || (searching && items.length > 0)
          return (
            <section key={group} aria-label={GROUP_TITLES[group]}>
              <button type="button" className={`group-toggle ${items.length > 0 ? GROUP_TOGGLE_TONE[group] : ''}`} aria-expanded={isOpen}
                onClick={() => setExpanded((current) => ({ ...current, [group]: !isOpen }))}>
                <Icon name="chevronDown" size={13} stroke={2.4} />
                {GROUP_TITLES[group]}<span className="count">{items.length}</span>
              </button>
              {isOpen && (
                <ul className="group-list">
                  {items.map((summary) => (
                    <li key={summary.chat.id}>
                      <ChatRow summary={summary} current={current?.chat.id === summary.chat.id} onOpen={() => state.openChat(summary.chat.id)} />
                    </li>
                  ))}
                </ul>
              )}
            </section>
          )
        })}
      </div>
      <WeekSpend />
    </nav>
  )
}

export function MachinesSection() {
  const live = useApp((state) => state.live)
  const status = useApp((state) => state.status)
  const offlineSince = useApp((state) => state.offlineSince)
  const daemonName = useApp((state) => state.daemonName)
  const row = machineRow(live, status, offlineSince, daemonName)
  const [open, setOpen] = useState<boolean | null>(null)
  const showsProblems = open ?? (row.level === 'amber' || row.level === 'red')
  return (
    <section className="machines" aria-label="Machines">
      <h3 className="machines-title">Machines</h3>
      <div className="machine">
        <button type="button" className="machine-row hover" aria-expanded={showsProblems} onClick={() => setOpen(!showsProblems)}
          aria-label={`${row.name}, ${row.summary}${row.level ? `, ${LEVEL_TITLE[row.level]}` : ''}`}>
          <span className={`light ${row.level ?? ''}`} aria-hidden="true" />
          <span className="name" aria-hidden="true">{row.name}</span>
          <span className={`numbers ${row.summary === 'Offline' ? 'offline' : ''}`} aria-hidden="true">{row.summary}</span>
        </button>
        {showsProblems && (
          <ul className="machine-problems" aria-label={`${row.name} problems`}>
            {row.problems.map((problem) => <li key={problem}>{problem}</li>)}
          </ul>
        )}
      </div>
    </section>
  )
}

const LEVEL_TITLE = { green: 'healthy', amber: 'needs attention', red: 'unhealthy' } as const

const BADGE_LABEL: Record<CommanderBadge, string> = { none: '', unread: ', new updates', readyToMerge: ', a task is ready to merge', needsYou: ', a task needs you' }
const BADGE_TONE: Record<CommanderBadge, string> = { none: '', unread: 'fill-accent', readyToMerge: 'fill-ready', needsYou: 'fill-need' }

export function GeneralRow({ badge, current }: { badge: CommanderBadge; current: boolean }) {
  const openGeneralChat = useApp((state) => state.openGeneralChat)
  const unread = badge !== 'none'
  const label = `General, all projects${BADGE_LABEL[badge]}`
  return (
    <button type="button" className={`chat-row hover general-row ${unread ? 'unread' : ''}`} aria-current={current ? 'page' : undefined}
      aria-label={label} onClick={() => void openGeneralChat()}>
      <span className="global-glyph" aria-hidden="true">
        <Icon name="sparkles" size={14} />
        {unread && <span className={`global-dot ${BADGE_TONE[badge]}`} />}
      </span>
      <span className="body" aria-hidden="true">
        <span className="top"><span className="name">General</span></span>
        <span className="meta"><span>All projects</span></span>
      </span>
    </button>
  )
}

const GROUP_TOGGLE_TONE: Record<ChatGroup, string> = { mergeQueue: 'ready', readyToMerge: 'ready', needsYou: 'attention', inProgress: '', notStarted: '', finished: '' }

function ChatRow({ summary, current, onOpen }: { summary: ChatSummary; current: boolean; onOpen: () => void }) {
  const tone = summary.queueEntry ? MERGE_QUEUE_STATE_TONE[summary.queueEntry.state] : STAGE_TONE[summary.stage]
  const showCrew = summary.stage !== 'finished' && summary.stage !== 'done' && summary.stage !== 'dropped'
  const busy = summary.stage === 'building' || summary.stage === 'inReview'
  const crew = showCrew ? summary.workers.slice(0, 3) : []
  const classes = ['chat-row', 'hover', needsAttention(summary.stage) ? 'attention' : '', summary.isUnread ? 'unread' : ''].join(' ')
  const queueState = summary.queueEntry ? MERGE_QUEUE_STATE_TITLES[summary.queueEntry.state] : null
  return (
    <button type="button" className={classes} aria-current={current ? 'page' : undefined} onClick={onOpen}
      aria-label={`${summary.chat.title}, ${queueState ?? STAGE_TITLES[summary.stage]}, ${summary.project.name}${summary.isUnread ? ', unread' : ''}`}>
      <span className={`state fill-${tone}`} aria-hidden="true" />
      <span className="body" aria-hidden="true">
        <span className="top">
          <span className="name">{summary.chat.title || 'New chat'}</span>
          <span className="time">{shortTime(summary.lastActivity)}</span>
        </span>
        <span className="meta">
          {queueState && <span className="queue-state" style={{ flex: 'none', color: `var(--${tone})`, fontWeight: 600 }}>{queueState}</span>}
          {queueState && <span style={{ flex: 'none', color: 'var(--text3)' }}>·</span>}
          <ProjectTile name={summary.project.name} />
          <span style={{ flex: 'none' }}>{summary.project.name}</span>
          <span style={{ flex: 'none', color: 'var(--text3)' }}>·</span>
          <span className="host">{hostTitle(summary.project.host)}</span>
          {summary.costUSD > 0 && <span className="mono">{formatCost(summary.costUSD)}</span>}
          {crew.length > 0 && (
            <span className="crew">
              {crew.map((agent) => <span key={agent.id}><Avatar kind={agentKind(agent)} name={agent.name} size={18} busy={busy} /></span>)}
            </span>
          )}
        </span>
      </span>
    </button>
  )
}

function WeekSpend() {
  const state = useApp()
  const records = selectRecords(state)
  const [open, setOpen] = useState(false)
  const spent = state.live.spend?.weekUSD ?? replicaWeekSpend(records.usage)
  const name = state.daemonName || 'Saturn'
  return (
    <>
      <button type="button" className="drawer-footer spend-button" aria-label={`Spend & limits, ${formatCost(spent)} this week`} onClick={() => setOpen(true)}>
        <span>{name}</span>
        <span style={{ marginLeft: 'auto' }}><span className="mono" style={{ color: 'var(--text)' }}>{formatCost(spent)}</span> · wk</span>
      </button>
      {open && <SpendLimitsPanel name={name} weekUSD={spent} monthUSD={state.live.spend?.monthUSD ?? replicaMonthSpend(records.usage)}
        limits={state.live.planLimits} onClose={() => setOpen(false)} />}
    </>
  )
}
