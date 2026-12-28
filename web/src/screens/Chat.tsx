import { useEffect, useMemo, useRef } from 'react'
import type { ChatSummary } from '../chats'
import { chatOwner, ownerKind, ownerTitle, projectLabel, stageLabel, STAGE_TONE, visibleProjects, withoutGlobal } from '../chats'
import { formatCost, hostTitle, plural } from '../format'
import type { LiveState } from '../protocol'
import type { Records } from '../records'
import { canClear, hasClearedHistory } from '../records'
import { isOffline, selectActivity, selectAttentionCount, selectCurrent, selectFocus, selectLive, selectRecords, selectSummaries, useApp, viewName } from '../store'
import { chatThread, currentActivity, reviewReady } from '../thread'
import { ClearedHistoryEntry } from './ClearedHistory'
import { MergeQueueCard, shownMergeQueue } from '../components/MergeQueueCard'
import { Avatar, Dots, IconButton, ProjectTile, StatusDot, usePendingAction } from '../ui'
import { Composer } from '../components/Composer'
import { WaitingBadge } from '../components/WaitingBadge'
import { ReviewCard, ThreadRow } from '../components/ThreadRow'

export function ChatScreen({ composing, onComposed }: { composing: boolean; onComposed: () => void }) {
  const state = useApp()
  const summary = selectCurrent(state)
  const attention = selectAttentionCount(state)
  const records = selectRecords(state)
  const review = summary ? reviewReady(records, summary) : null
  const focus = selectFocus(state)
  const showOffline = !!focus && (focus.primary ? state.everOnline && state.status !== 'online' : focus.status !== 'online' && (focus.everOnline || isOffline(focus.status)))
  return (
    <main className="chat-screen" aria-label="Chat">
      <header className="chat-header">
        <IconButton label="Open chats" icon="menu" className="open-chats" expanded={state.drawer === 'left'} onClick={() => state.setDrawer('left')}>
          {attention > 0 && <span className="badge-dot fill-need" role="img" aria-label={`${plural(attention, 'chat')} need${attention === 1 ? 's' : ''} you`} />}
        </IconButton>
        {composing || !summary ? <NewChatHeading /> : <ChatHeading summary={summary} />}
        <IconButton label="Open task details" icon="details" className="open-details" expanded={state.drawer === 'right'} onClick={() => state.setDrawer('right')}>
          {summary && !composing && (review || summary.stage === 'readyToMerge' || summary.stage === 'needsYou' || summary.stage === 'stuck') && (
            <span className={`badge-dot fill-${review ? 'review' : STAGE_TONE[summary.stage]}`} aria-hidden="true" />
          )}
        </IconButton>
      </header>
      {showOffline && <OfflineBanner />}
      {composing || !summary ? <NewChatLog /> : <ChatLog summary={summary} />}
      {state.notice && (
        <div className="notice" role="alert">
          <span>{state.notice}</span>
          <IconButton label="Dismiss" icon="close" className="muted" onClick={() => state.showNotice(null)} />
        </div>
      )}
      {summary && !composing && <MergeQueueDock summary={summary} />}
      <Composer summary={composing ? null : summary} onComposed={onComposed} />
    </main>
  )
}

function MergeQueueDock({ summary }: { summary: ChatSummary }) {
  const entries = useApp((state) => selectLive(state).mergeQueue)
  const shown = shownMergeQueue(summary.chat, summary.project, entries)
  if (shown.length === 0) return null
  return <div className="merge-queue-dock"><MergeQueueCard entries={shown} /></div>
}

const RECONNECT_COOLDOWN_MS = 2000

function OfflineBanner() {
  const focus = useApp(selectFocus)
  const status = useApp((state) => (focus && !focus.primary ? focus.status : state.status))
  const target = focus && !focus.primary ? viewName(focus) : 'Saturn'
  const [runPending, retrying] = usePendingAction()
  const reconnect = () => runPending(async () => {
    selectFocus(useApp.getState())?.connection.reconnectNow()
    await new Promise((resolve) => setTimeout(resolve, RECONNECT_COOLDOWN_MS))
  })
  return (
    <div className="offline-banner" role="status">
      {status === 'syncing' ? `Catching up with ${target}…` : `${target === 'Saturn' ? 'Offline' : `${target} offline`} · reconnecting to ${target}`}
      {status === 'offline' && <button type="button" className="button small" disabled={retrying} aria-busy={retrying} onClick={reconnect}>Retry</button>}
    </div>
  )
}

function ChatHeading({ summary }: { summary: ChatSummary }) {
  const tone = STAGE_TONE[summary.stage]
  const pulse = summary.stage === 'building' || summary.stage === 'inReview'
  return (
    <div className="chat-heading">
      <span className="chat-title-line">
        <StatusDot tone={tone} label={stageLabel(summary.stage, summary.waitingOn)} pulse={pulse} />
        <h1 className="chat-title">{summary.chat.title || 'New chat'}</h1>
      </span>
      <WaitingBadge summary={summary} />
      <span className="chat-subtitle">
        <span className="owner-tier">{ownerTitle(summary)}</span> ·
        <ProjectTile name={projectLabel(summary)} size={12} />
        {projectLabel(summary)} · {summary.machine ?? hostTitle(summary.project.host)}
        {summary.costUSD > 0 && <> · <span className="mono">{formatCost(summary.costUSD)}</span></>}
      </span>
    </div>
  )
}

function NewChatHeading() {
  return (
    <div className="chat-heading">
      <span className="chat-title-line"><h1 className="chat-title">New chat</h1></span>
      <span className="chat-subtitle">Tell the Commander what you need</span>
    </div>
  )
}

function useStickToBottom(dependency: unknown) {
  const ref = useRef<HTMLDivElement>(null)
  useEffect(() => {
    const element = ref.current
    if (element) element.scrollTop = element.scrollHeight
  }, [dependency])
  return ref
}

function ChatLog({ summary }: { summary: ChatSummary }) {
  const owner = ownerTitle(summary)
  const state = useApp()
  const records = selectRecords(state)
  const review = reviewReady(records, summary)
  const lines = selectActivity(state)[summary.chat.id]
  const online = selectFocus(state)?.status === 'online'
  const live = selectLive(state)
  useEffect(() => {
    if (!lines && online) state.loadActivity(summary.chat.id)
  }, [lines, online, summary.chat.id])
  const items = useMemo(
    () => chatThread(records, summary.chat.id, lines).filter((item) => !(item.type === 'approval' && item.request.id === review?.requestID)),
    [records, summary.chat.id, lines, review?.requestID],
  )
  const activity = currentActivity(records, summary, live, lines)
  const queued = queuedMessageIDs(records, summary.chat.id, live)
  const ref = useStickToBottom(`${summary.chat.id}-${items.length}-${activity?.text}-${review?.run.id}`)
  return (
    <div className="chat-log" role="log" aria-label={`Chat with the ${owner}`} ref={ref}>
      <div className="chat-log-inner">
        {canClear(summary.chat) && hasClearedHistory(summary.chat) && <ClearedHistoryEntry chatID={summary.chat.id} kind={ownerKind(summary)} />}
        {items.length === 0 && <p className="note-line">No messages yet.</p>}
        {items.map((item) => <ThreadRow key={item.id} item={item} queued={queued} owner={ownerKind(summary)} />)}
        {review && <ReviewCard summary={summary} />}
        {activity && (
          <span className="typing" role="status">
            <Avatar kind={activity.kind} name={activity.agent?.name} size={20} busy />
            <span>{activity.text}</span>
            <Dots />
          </span>
        )}
      </div>
    </div>
  )
}

function NewChatLog() {
  const state = useApp()
  const summaries = selectSummaries(state)
  const projects = visibleProjects(selectRecords(state))
  const empty = withoutGlobal(summaries.open).length === 0 && withoutGlobal(summaries.closed).length === 0
  return (
    <div className="chat-log" role="log" aria-label="New chat">
      <div className="empty">
        <h2>{empty ? 'No chats yet' : 'Start a chat'}</h2>
        {projects.length === 0
          ? <span>Open a project in Saturn on your Mac. Chats and workers live inside a project.</span>
          : <span>Tell the Commander what you need. It writes a spec, and a Pilot runs it with its crew and brings the result back here.</span>}
      </div>
    </div>
  )
}

function queuedMessageIDs(records: Records, chatID: number, live: LiveState): Set<number> {
  const owner = chatOwner(records, chatID)
  return new Set(owner ? live.agents.get(owner.id)?.queuedMessageIds ?? [] : [])
}
