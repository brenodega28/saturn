import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react'
import type { ChatSummary } from '../chats'
import { ownerKind, ownerTitle, projectLabel, stageLabel, STAGE_TONE, visibleProjects } from '../chats'
import { formatCost, hostTitle, plural } from '../format'
import { canClear, hasClearedHistory } from '../records'
import {
  selectActivity, selectAttentionCount, selectChatThread, selectCurrent, selectCurrentActivity,
  selectCurrentHasReview, selectCurrentReview, selectFocus, selectIsEmpty, selectLive,
  selectQueuedMessageIDs, selectRecords, selectShowOffline, useApp, viewName,
} from '../store'
import { ClearedHistoryEntry } from './ClearedHistory'
import { MergeQueueCard, shownMergeQueue } from '../components/MergeQueueCard'
import { Avatar, Dots, IconButton, ProjectTile, StatusDot, usePendingAction } from '../ui'
import { Composer } from '../components/Composer'
import { WaitingBadge } from '../components/WaitingBadge'
import { ReviewCard, ThreadRow } from '../components/ThreadRow'

const CHAT_WINDOW_SIZE = 120
const CHAT_WINDOW_STEP = 120
const AUTO_EXPAND_THRESHOLD_PX = 120

export function ChatScreen({ composing, onComposed }: { composing: boolean; onComposed: () => void }) {
  const summary = useApp(selectCurrent)
  const attention = useApp(selectAttentionCount)
  const hasReview = useApp(selectCurrentHasReview)
  const drawer = useApp((state) => state.drawer)
  const notice = useApp((state) => state.notice)
  const showOffline = useApp(selectShowOffline)
  const setDrawer = useApp((state) => state.setDrawer)
  const showNotice = useApp((state) => state.showNotice)
  return (
    <main className="chat-screen" aria-label="Chat">
      <header className="chat-header">
        <IconButton label="Open chats" icon="menu" className="open-chats" expanded={drawer === 'left'} onClick={() => setDrawer('left')}>
          {attention > 0 && <span className="badge-dot fill-need" role="img" aria-label={`${plural(attention, 'chat')} need${attention === 1 ? 's' : ''} you`} />}
        </IconButton>
        {composing || !summary ? <NewChatHeading /> : <ChatHeading summary={summary} />}
        <IconButton label="Open task details" icon="details" className="open-details" expanded={drawer === 'right'} onClick={() => setDrawer('right')}>
          {summary && !composing && (hasReview || summary.stage === 'readyToMerge' || summary.stage === 'needsYou' || summary.stage === 'stuck') && (
            <span className={`badge-dot fill-${hasReview ? 'review' : STAGE_TONE[summary.stage]}`} aria-hidden="true" />
          )}
        </IconButton>
      </header>
      {showOffline && <OfflineBanner />}
      {composing || !summary ? <NewChatLog /> : <ChatLog summary={summary} />}
      {notice && (
        <div className="notice" role="alert">
          <span>{notice}</span>
          <IconButton label="Dismiss" icon="close" className="muted" onClick={() => showNotice(null)} />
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
        {summary.chat.kind === 'task' && summary.costUSD > 0 && <> · <span className="mono">{formatCost(summary.costUSD)}</span></>}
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

function ChatLog({ summary }: { summary: ChatSummary }) {
  const chatID = summary.chat.id
  const owner = ownerTitle(summary)
  const ownerType = ownerKind(summary)
  const review = useApp((state) => selectCurrentReview(state, summary))
  const reviewRequestID = review?.requestID ?? null
  const items = useApp((state) => selectChatThread(state, chatID, reviewRequestID))
  const hasLines = useApp((state) => selectActivity(state)[chatID] !== undefined)
  const online = useApp((state) => selectFocus(state)?.status === 'online')
  const activity = useApp((state) => selectCurrentActivity(state, summary))
  const queued = useApp((state) => selectQueuedMessageIDs(state, chatID))
  const loadActivity = useApp((state) => state.loadActivity)

  const [windowState, setWindowState] = useState<{ chatID: number; limit: number }>({ chatID, limit: CHAT_WINDOW_SIZE })
  const limit = windowState.chatID === chatID ? windowState.limit : CHAT_WINDOW_SIZE
  const hiddenCount = Math.max(0, items.length - limit)
  const visibleItems = hiddenCount > 0 ? items.slice(hiddenCount) : items

  const ref = useRef<HTMLDivElement>(null)
  const preserveScrollRef = useRef<{ height: number; top: number } | null>(null)

  useEffect(() => {
    if (!hasLines && online) loadActivity(chatID)
  }, [hasLines, online, chatID, loadActivity])

  const expandEarlier = useCallback(() => {
    const element = ref.current
    if (element) preserveScrollRef.current = { height: element.scrollHeight, top: element.scrollTop }
    setWindowState((prev) => ({
      chatID,
      limit: (prev.chatID === chatID ? prev.limit : CHAT_WINDOW_SIZE) + CHAT_WINDOW_STEP,
    }))
  }, [chatID])

  useLayoutEffect(() => {
    const snapshot = preserveScrollRef.current
    const element = ref.current
    if (!snapshot || !element) return
    preserveScrollRef.current = null
    element.scrollTop = snapshot.top + (element.scrollHeight - snapshot.height)
  }, [limit])

  const stickKey = `${chatID}-${items.length}-${activity?.text}-${review?.run.id}`
  useEffect(() => {
    const element = ref.current
    if (element) element.scrollTop = element.scrollHeight
  }, [stickKey])

  const handleScroll = useCallback(() => {
    if (hiddenCount === 0) return
    const element = ref.current
    if (element && element.scrollTop < AUTO_EXPAND_THRESHOLD_PX) expandEarlier()
  }, [hiddenCount, expandEarlier])

  return (
    <div className="chat-log" role="log" aria-label={`Chat with the ${owner}`} ref={ref} onScroll={handleScroll}>
      <div className="chat-log-inner">
        {canClear(summary.chat) && hasClearedHistory(summary.chat) && <ClearedHistoryEntry chatID={chatID} kind={ownerType} />}
        {hiddenCount > 0 && (
          <button type="button" className="button show-earlier" onClick={expandEarlier}>
            Show earlier messages ({hiddenCount})
          </button>
        )}
        {items.length === 0 && <p className="note-line">No messages yet.</p>}
        {visibleItems.map((item) => (
          <ThreadRow key={item.id} item={item} isQueued={item.type === 'user' && queued.has(item.message.id)} owner={ownerType} />
        ))}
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
  const empty = useApp(selectIsEmpty)
  const hasProjects = useApp((state) => visibleProjects(selectRecords(state)).length > 0)
  return (
    <div className="chat-log" role="log" aria-label="New chat">
      <div className="empty">
        <h2>{empty ? 'No chats yet' : 'Start a chat'}</h2>
        {!hasProjects
          ? <span>Open a project in Saturn on your Mac. Chats and workers live inside a project.</span>
          : <span>Tell the Commander what you need. It writes a spec, and a Pilot runs it with its crew and brings the result back here.</span>}
      </div>
    </div>
  )
}
