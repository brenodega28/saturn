import { useMemo, useState } from 'react'
import type { CommanderBadge } from '../chats'
import { commanderBadge, filterChats, generalChat, groupChats, historyCounts, projectSections, visibleProjects, withoutGlobal } from '../chats'
import { MachinesStrip } from '../components/MachinesStrip'
import { NeedsYouToggle } from '../components/NeedsYouToggle'
import { ProjectRow, TaskChatRow } from '../components/ProjectRow'
import { formatCost } from '../format'
import { selectCurrent, selectRecords, selectSummaries, useApp } from '../store'
import { readStored, writeStored } from '../storage'
import { Icon, IconButton, usePendingAction } from '../ui'
import { SpendLimitsPanel, replicaMonthSpend, replicaWeekSpend } from './SpendLimitsPanel'

const NEEDS_YOU_KEY = 'sidebar.needsYouOnly'
const projectOpenKey = (daemonID: string, projectID: number) => `sidebar.projectOpen.${daemonID}-${projectID}`

function readOpen(key: string): boolean | null {
  const stored = readStored(key)
  return stored === null ? null : stored === 'true'
}

export function ChatsDrawer({ onNewChat }: { onNewChat: () => void }) {
  const state = useApp()
  const summaries = selectSummaries(state)
  const records = selectRecords(state)
  const projects = visibleProjects(records)
  const global = generalChat(records)
  const current = selectCurrent(state)
  const [needsYouOnly, setNeedsYouOnly] = useState(() => readStored(NEEDS_YOU_KEY) === 'true')
  const [openOverrides, setOpenOverrides] = useState<Record<string, boolean>>({})
  const [historyOpen, setHistoryOpen] = useState(false)
  const search = state.search.trim().toLowerCase()
  const allOpen = useMemo(() => filterChats(withoutGlobal(summaries.open), null, state.search), [summaries, state.search])
  const grouped = useMemo(() => groupChats(allOpen), [allOpen])
  const openChats = useMemo(() => allOpen.filter((summary) => !grouped.mergeQueue.includes(summary)), [allOpen, grouped])
  const sidebar = useMemo(() => {
    const result = projectSections(projects, openChats, needsYouOnly)
    if (!search) return result
    return { ...result, projects: result.projects.filter((entry) => entry.project.name.toLowerCase().includes(search) || entry.chats.length > 0 || entry.commander) }
  }, [projects, openChats, needsYouOnly, search])
  const needsYouTotal = useMemo(() => projectSections(projects, withoutGlobal(summaries.open), false).needsYouTotal, [projects, summaries])
  const queued = grouped.mergeQueue
  const ready = grouped.readyToMerge
  const history = useMemo(() => [...withoutGlobal(summaries.open).filter((summary) => summary.stage === 'finished'), ...withoutGlobal(summaries.closed)], [summaries])
  const counts = historyCounts(history)
  const daemonID = state.daemonID || 'daemon'

  const toggleNeedsYou = () => {
    setNeedsYouOnly(!needsYouOnly)
    writeStored(NEEDS_YOU_KEY, String(!needsYouOnly))
  }
  const isOpen = (projectID: number, rank: number) => {
    if (needsYouOnly || search) return true
    const key = projectOpenKey(daemonID, projectID)
    return openOverrides[key] ?? readOpen(key) ?? rank < 2
  }
  const toggleOpen = (projectID: number, rank: number) => {
    const key = projectOpenKey(daemonID, projectID)
    const next = !isOpen(projectID, rank)
    setOpenOverrides((overrides) => ({ ...overrides, [key]: next }))
    writeStored(key, String(next))
  }
  const openCommander = (entry: (typeof sidebar.projects)[number]) => {
    if (entry.commander) state.openChat(entry.commander.chat.id)
    else void state.openCommanderChat(entry.projectId)
  }

  return (
    <nav className="drawer left" aria-label="Chats">
      <div className="drawer-header">
        <h2 className="drawer-title">Chats</h2>
        <IconButton label="New chat" icon="plus" onClick={onNewChat} />
        <IconButton label="Close chats" icon="close" className="muted close-drawer" onClick={() => state.setDrawer('none')} />
      </div>
      <div className="drawer-tools">
        <div className="search-row">
          <label className="search">
            <Icon name="search" size={17} />
            <input type="search" placeholder="Search" aria-label="Search chats and projects" value={state.search} onChange={(event) => state.setSearch(event.target.value)} />
          </label>
          <NeedsYouToggle count={needsYouTotal} on={needsYouOnly} onToggle={toggleNeedsYou} />
        </div>
      </div>
      <div className="drawer-body">
        <GeneralRow badge={global ? commanderBadge(records, global) : 'none'} current={current !== null && current.chat.id === global?.id} />
        {queued.length > 0 && (
          <section aria-label="Merge Queue">
            <h3 className="section-head ready">Merge Queue<span className="count">{queued.length}</span></h3>
            <ul className="group-list">
              {queued.map((summary) => (
                <li key={summary.chat.id}><TaskChatRow summary={summary} current={current?.chat.id === summary.chat.id} onOpen={() => state.openChat(summary.chat.id)} /></li>
              ))}
            </ul>
          </section>
        )}
        {ready.length > 0 && (
          <section aria-label="Ready to merge">
            <h3 className="section-head ready">Ready to merge<span className="count">{ready.length}</span></h3>
            <ul className="group-list">
              {ready.map((summary) => (
                <li key={summary.chat.id}><TaskChatRow summary={summary} current={current?.chat.id === summary.chat.id} onOpen={() => state.openChat(summary.chat.id)} /></li>
              ))}
            </ul>
          </section>
        )}
        <section aria-label="Projects">
          <h3 className="section-head">
            {needsYouOnly ? 'Needs you' : 'Projects'}<span className="count">{sidebar.projects.length}</span>
            <span className="hint">{needsYouOnly ? 'Tap again to show all' : 'Active first'}</span>
          </h3>
          {sidebar.projects.length === 0 && (
            <p className="drawer-empty">{needsYouOnly ? 'Nothing needs you.' : search ? 'No chats match.' : 'No projects yet.'}</p>
          )}
          {sidebar.projects.map((entry) => (
            <ProjectRow key={entry.projectId} entry={entry} open={isOpen(entry.projectId, entry.rank)} current={current?.chat.id ?? null}
              onToggle={() => toggleOpen(entry.projectId, entry.rank)} onOpenCommander={() => openCommander(entry)}
              onNewChat={() => state.setComposing(true, entry.projectId)} onOpenChat={state.openChat} />
          ))}
        </section>
        {!needsYouOnly && history.length > 0 && (
          <section aria-label="Finished">
            <button type="button" className="finished-row hover" aria-expanded={historyOpen} onClick={() => setHistoryOpen(!historyOpen)}>
              <span>Finished {counts.finished} · Closed {counts.closed}</span>
              <Icon name="chevronRight" size={15} stroke={2.2} />
            </button>
            {historyOpen && (
              <ul className="group-list">
                {history.map((summary) => (
                  <li key={summary.chat.id}><TaskChatRow summary={summary} current={current?.chat.id === summary.chat.id} onOpen={() => state.openChat(summary.chat.id)} /></li>
                ))}
              </ul>
            )}
          </section>
        )}
      </div>
      <MachinesStrip />
      <WeekSpend />
    </nav>
  )
}

const BADGE_LABEL: Record<CommanderBadge, string> = { none: '', unread: ', new updates', readyToMerge: ', a task is ready to merge', needsYou: ', a task needs you' }
const BADGE_TONE: Record<CommanderBadge, string> = { none: '', unread: 'fill-accent', readyToMerge: 'fill-ready', needsYou: 'fill-need' }

export function GeneralRow({ badge, current }: { badge: CommanderBadge; current: boolean }) {
  const openGeneralChat = useApp((state) => state.openGeneralChat)
  const [runPending, opening] = usePendingAction()
  const unread = badge !== 'none'
  const label = `General, all projects${BADGE_LABEL[badge]}`
  return (
    <button type="button" className={`chat-row hover general-row ${unread ? 'unread' : ''}`} aria-current={current ? 'page' : undefined}
      aria-label={label} aria-busy={opening} onClick={() => void runPending(openGeneralChat)}>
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
