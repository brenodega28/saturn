import { useCallback, useMemo, useRef, useState } from 'react'
import type { ChatSummary, CommanderBadge } from '../chats'
import { commanderBadge, filterChats, generalChat, historyCounts, needsAttention, opensByDefault, withoutGlobal } from '../chats'
import { MachinesStrip } from '../components/MachinesStrip'
import { NeedsYouToggle } from '../components/NeedsYouToggle'
import { ProjectRow, TaskChatRow } from '../components/ProjectRow'
import type { MachineProjectEntry } from '../fleet'
import { chatKey, mergeProjectSections } from '../fleet'
import { formatCost } from '../format'
import { isSameChat, selectAllSummaries, selectCurrent, selectPrimaryRecords, selectSlices, useApp } from '../store'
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
  const summaries = useApp(selectAllSummaries)
  const slices = useApp(selectSlices)
  const current = useApp(selectCurrent)
  const searchValue = useApp((state) => state.search)
  const daemonID = useApp((state) => state.daemonID)
  const setDrawer = useApp((state) => state.setDrawer)
  const setSearch = useApp((state) => state.setSearch)
  const openChat = useApp((state) => state.openChat)
  const openCommanderChat = useApp((state) => state.openCommanderChat)

  const records = slices[0].records
  const global = useMemo(() => generalChat(records), [records])
  const generalBadge = useMemo(() => (global ? commanderBadge(records, global) : 'none'), [records, global])
  const [needsYouOnly, setNeedsYouOnly] = useState(() => readStored(NEEDS_YOU_KEY) === 'true')
  const [openOverrides, setOpenOverrides] = useState<Record<string, boolean>>({})
  const [historyOpen, setHistoryOpen] = useState(false)
  const storedOpenCache = useRef(new Map<string, boolean | null>())
  const search = searchValue.trim().toLowerCase()

  const openNonGlobal = useMemo(() => withoutGlobal(summaries.open), [summaries])
  const baseSidebar = useMemo(() => mergeProjectSections(slices, openNonGlobal, false), [slices, openNonGlobal])
  const needsYouTotal = baseSidebar.needsYouTotal

  const sidebar = useMemo(() => {
    if (!search) {
      if (!needsYouOnly) return baseSidebar
      const filtered = baseSidebar.projects
        .filter((entry) => entry.needsYouCount > 0)
        .map((entry) => ({ ...entry, queued: [], ready: [], chats: entry.chats.filter((item) => needsAttention(item.stage)) }))
      return { ...baseSidebar, projects: filtered }
    }
    const matching = filterChats(openNonGlobal, null, searchValue)
    const result = mergeProjectSections(slices, matching, needsYouOnly)
    return {
      ...result,
      projects: result.projects.filter(
        (entry) => entry.project.name.toLowerCase().includes(search) || entry.chats.length > 0 || entry.queued.length > 0 || entry.ready.length > 0 || entry.commander,
      ),
    }
  }, [baseSidebar, slices, openNonGlobal, searchValue, needsYouOnly, search])

  const history = useMemo(
    () => [...openNonGlobal.filter((summary) => summary.stage === 'finished'), ...withoutGlobal(summaries.closed)],
    [openNonGlobal, summaries.closed],
  )
  const counts = useMemo(() => historyCounts(history), [history])
  const primaryKey = daemonID || 'daemon'

  const toggleNeedsYou = useCallback(() => {
    setNeedsYouOnly((prev) => {
      const next = !prev
      writeStored(NEEDS_YOU_KEY, String(next))
      return next
    })
  }, [])

  const readCachedOpen = useCallback((key: string): boolean | null => {
    const cache = storedOpenCache.current
    if (cache.has(key)) return cache.get(key) ?? null
    const value = readOpen(key)
    cache.set(key, value)
    return value
  }, [])

  const isOpen = (entry: MachineProjectEntry) => {
    if (needsYouOnly || search) return true
    const key = projectOpenKey(entry.primary ? primaryKey : entry.daemonID, entry.projectId)
    return openOverrides[key] ?? readCachedOpen(key) ?? opensByDefault(entry)
  }

  const toggleOpen = useCallback((entry: MachineProjectEntry) => {
    const key = projectOpenKey(entry.primary ? primaryKey : entry.daemonID, entry.projectId)
    setOpenOverrides((overrides) => {
      const currentOpen = overrides[key] ?? readCachedOpen(key) ?? opensByDefault(entry)
      const next = !currentOpen
      storedOpenCache.current.set(key, next)
      writeStored(key, String(next))
      return { ...overrides, [key]: next }
    })
  }, [primaryKey, readCachedOpen])

  const openCommander = useCallback((entry: MachineProjectEntry) => {
    if (entry.commander) openChat(entry.commander.chat.id, entry.daemonID)
    else void openCommanderChat(entry.projectId, entry.daemonID)
  }, [openChat, openCommanderChat])

  const openSummary = useCallback((summary: ChatSummary) => {
    openChat(summary.chat.id, summary.daemonID)
  }, [openChat])

  return (
    <nav className="drawer left" aria-label="Chats">
      <div className="drawer-header">
        <h2 className="drawer-title">Chats</h2>
        <IconButton label="New chat" icon="plus" onClick={onNewChat} />
        <IconButton label="Close chats" icon="close" className="muted close-drawer" onClick={() => setDrawer('none')} />
      </div>
      <div className="drawer-tools">
        <div className="search-row">
          <label className="search">
            <Icon name="search" size={17} />
            <input type="search" placeholder="Search" aria-label="Search chats and projects" value={searchValue} onChange={(event) => setSearch(event.target.value)} />
          </label>
          <NeedsYouToggle count={needsYouTotal} on={needsYouOnly} onToggle={toggleNeedsYou} />
        </div>
      </div>
      <div className="drawer-body">
        <GeneralRow badge={generalBadge} current={current !== null && current.daemonID === daemonID && current.chat.id === global?.id} />
        <section aria-label="Projects">
          <h3 className="section-head">
            {needsYouOnly ? 'Needs you' : 'Projects'}<span className="count">{sidebar.projects.length}</span>
            <span className="hint">{needsYouOnly ? 'Tap again to show all' : 'Active first'}</span>
          </h3>
          {sidebar.projects.length === 0 && (
            <p className="drawer-empty">{needsYouOnly ? 'Nothing needs you.' : search ? 'No chats match.' : 'No projects yet.'}</p>
          )}
          {sidebar.projects.map((entry) => {
            const entryCurrent = current !== null && (current.daemonID ?? '') === entry.daemonID && current.project.id === entry.projectId ? current : null
            return (
              <ProjectRow key={`${entry.daemonID}:${entry.projectId}`} entry={entry} open={isOpen(entry)} current={entryCurrent}
                onToggle={toggleOpen} onOpenCommander={openCommander} onOpenChat={openSummary} />
            )
          })}
          {sidebar.offlineMachines.map((machine) => (
            <p key={machine} className="machine-offline" role="status">{machine} offline</p>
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
                  <li key={chatKey(summary)}><TaskChatRow summary={summary} current={isSameChat(current, summary)} onOpen={openSummary} /></li>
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

function GeneralRow({ badge, current }: { badge: CommanderBadge; current: boolean }) {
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
  const daemonName = useApp((state) => state.daemonName)
  const liveSpend = useApp((state) => state.live.spend)
  const planLimits = useApp((state) => state.live.planLimits)
  const usage = useApp((state) => selectPrimaryRecords(state).usage)
  const [open, setOpen] = useState(false)
  const spent = useMemo(() => liveSpend?.weekUSD ?? replicaWeekSpend(usage), [liveSpend, usage])
  const monthUSD = useMemo(() => (open ? liveSpend?.monthUSD ?? replicaMonthSpend(usage) : 0), [open, liveSpend, usage])
  const name = daemonName || 'Saturn'
  return (
    <>
      <button type="button" className="drawer-footer spend-button" aria-label={`Spend & limits, ${formatCost(spent)} this week`} onClick={() => setOpen(true)}>
        <span>{name}</span>
        <span style={{ marginLeft: 'auto' }}><span className="mono" style={{ color: 'var(--text)' }}>{formatCost(spent)}</span> · wk</span>
      </button>
      {open && <SpendLimitsPanel name={name} weekUSD={spent} monthUSD={monthUSD}
        limits={planLimits} onClose={() => setOpen(false)} />}
    </>
  )
}
