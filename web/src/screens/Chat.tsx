import { type KeyboardEvent, useEffect, useId, useMemo, useRef, useState } from 'react'
import type { ChatSummary } from '../chats'
import { chatOwner, ownerKind, ownerTitle, projectLabel, STAGE_TITLES, STAGE_TONE, visibleProjects, withoutGlobal } from '../chats'
import type { ChatAttachment, Commands, SlashCommand } from '../commands'
import { CLEAR_COMMAND, slashCommand, slashSuggestions } from '../commands'
import { clockTime, effortTitle, formatCost, hostTitle, modelSupportsEffort, modelTitle, plural, workflowTitle } from '../format'
import type { ActivityAction, FinishProgress, SpecWorkerArgs, TaskActivityLine } from '../protocol'
import { newUUID, toBase64 } from '../protocol'
import type { LiveState } from '../protocol'
import type { AgentKind, ChatRequest, ChatMessage, Records } from '../records'
import { KIND_NAMES, canClear, hasClearedHistory, runHold } from '../records'
import { isOffline, selectActivity, selectAttentionCount, selectCurrent, selectDiff, selectFocus, selectFocusOffline, selectLive, selectRecords, selectSummaries, useApp, viewName } from '../store'
import type { RunEvent, SpecInfo, TaskApprovalRef, ThreadItem } from '../thread'
import { chatChecks, chatThread, checksLabel, currentActivity, finishProgressLabel, reviewReady, shownFinishProgress, specTargetLabel, taskApprovalState } from '../thread'
import { RepoRatingMessage } from './RepoRatingCard'
import { ClearedHistoryEntry } from './ClearedHistory'
import { MergeQueueCard, shownMergeQueue } from '../components/MergeQueueCard'
import { Avatar, Dots, Icon, IconButton, ProjectTile, StatusDot, usePendingAction } from '../ui'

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

export function OfflineBanner() {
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
        <StatusDot tone={tone} label={STAGE_TITLES[summary.stage]} pulse={pulse} />
        <h1 className="chat-title">{summary.chat.title || 'New chat'}</h1>
      </span>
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
  const activity = currentActivity(records, summary, live)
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

export function queuedMessageIDs(records: Records, chatID: number, live: LiveState): Set<number> {
  const owner = chatOwner(records, chatID)
  return new Set(owner ? live.agents.get(owner.id)?.queuedMessageIds ?? [] : [])
}

export type NotePart = { text: string } | { text: string; chatID: number; messageID?: number }

const CHAT_LINK = /(?:saturn|ensemble):\/\/chat\/(\d+)(?:\?(?:daemon=[0-9a-f-]{36}|message=(\d+))(?:&(?:daemon=[0-9a-f-]{36}|message=(\d+)))?)?/gi

export function noteParts(text: string): NotePart[] {
  const parts: NotePart[] = []
  let last = 0
  for (const match of text.matchAll(CHAT_LINK)) {
    const start = match.index ?? 0
    if (start > last) parts.push({ text: text.slice(last, start) })
    const message = match[2] ?? match[3]
    parts.push({ text: match[0], chatID: Number(match[1]), ...(message ? { messageID: Number(message) } : {}) })
    last = start + match[0].length
  }
  if (last < text.length) parts.push({ text: text.slice(last) })
  return parts
}

function NoteLine({ text }: { text: string }) {
  const openChat = useApp((state) => state.openChat)
  return (
    <p className="note-line">
      {noteParts(text).map((part, index) => 'chatID' in part
        ? <a key={index} className="note-link" href={`#chat-${part.chatID}`} onClick={(event) => { event.preventDefault(); openChat(part.chatID) }}>{part.text}</a>
        : <span key={index}>{part.text}</span>)}
    </p>
  )
}

function UserBubble({ message, queued }: { message: ChatMessage; queued: boolean }) {
  if (!queued) return <div className="bubble">{message.text}</div>
  return (
    <div className="user-message">
      <div className="bubble">{message.text}</div>
      <span className="queued-mark" role="img" aria-label="Queued, not read yet">
        <svg width={12} height={12} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" aria-hidden="true">
          <circle cx={12} cy={12} r={9} /><path d="M12 7v5l3 2" />
        </svg>
        Queued
      </span>
    </div>
  )
}

function ThreadRow({ item, queued, owner }: { item: ThreadItem; queued: Set<number>; owner: AgentKind }) {
  switch (item.type) {
    case 'user': return <UserBubble message={item.message} queued={queued.has(item.message.id)} />
    case 'agent': return <AgentText message={item.message} kind={owner} />
    case 'note': return <NoteLine text={item.text} />
    case 'spec': return <SpecCard message={item.message} info={item.info} />
    case 'proposal': return <ProposalCard message={item.message} />
    case 'permission': return <PermissionCard message={item.message} />
    case 'repoRating': return <RepoRatingMessage message={item.message} />
    case 'question': return <QuestionCard request={item.request} />
    case 'approval': return <ApprovalCard request={item.request} />
    case 'problem': return <ProblemCard request={item.request} />
    case 'events': return <EventRows events={item.events} />
    case 'activity': return <ActivityLine line={item.line} />
    case 'taskApproval': return <TaskApprovalCard approval={item.approval} />
  }
}

const AGENT_KINDS: AgentKind[] = ['general', 'commander', 'pilot', 'builder', 'checker']

export function ActivityLine({ line }: { line: TaskActivityLine }) {
  const kind = AGENT_KINDS.find((candidate) => candidate === line.role) ?? 'builder'
  return (
    <section className="activity-line" aria-label={`${line.agentName} activity`}>
      <span className="activity-agent"><Avatar kind={kind} name={line.agentName} size={18} />{line.agentName}</span>
      {line.actions.map((action) => (
        <ActivityActionRow key={action.key} action={action} tools={line.tools.filter((tool) => tool.actionKeys.includes(action.key))} isRunning={line.isRunning} />
      ))}
      <ActivityLiveRow line={line} />
    </section>
  )
}

export function activityLiveLabel(line: TaskActivityLine): string | null {
  if (!line.isRunning) return null
  const current = line.tools.findLast((tool) => !tool.isFinished)
  if (!current) return 'Working…'
  return current.target.trim() || current.name
}

function ActivityLiveRow({ line }: { line: TaskActivityLine }) {
  const label = activityLiveLabel(line)
  if (label === null) return null
  return (
    <div className="activity-live" aria-live="polite">
      <span className="activity-status" aria-hidden="true"><span className="activity-spinner" /></span>
      <code>{label}</code>
    </div>
  )
}

export function ActivityActionRow({ action, tools, isRunning }: { action: ActivityAction; tools: TaskActivityLine['tools']; isRunning: boolean }) {
  const [expanded, setExpanded] = useState(false)
  const detailsID = useId()
  const failures = tools.filter((tool) => tool.isError).length
  const working = isRunning && tools.some((tool) => !tool.isFinished)
  const state = failures > 0 ? `${failures} failed` : working ? 'working' : 'done'
  return (
    <div className={`activity-action${expanded ? ' expanded' : ''}`}>
      <button type="button" className="activity-toggle" aria-expanded={expanded} aria-controls={detailsID} aria-label={`${action.label}, ${state}`} onClick={() => setExpanded(!expanded)}>
        <span className="activity-status" aria-hidden="true">
          {failures > 0 ? <span className="activity-failures">✕ {failures}</span> : working ? <span className="activity-spinner" /> : <span className="activity-check">✓</span>}
        </span>
        <span className="activity-label">{action.label}</span>
        <span className="activity-chevron" aria-hidden="true">›</span>
      </button>
      {expanded && (
        <ul className="activity-tools" id={detailsID}>
          {tools.map((tool) => (
            <li key={tool.id} className={tool.isError ? 'failed' : undefined}>
              {tool.isError && <span className="sr-only">Failed: </span>}
              <code>{tool.target || tool.name}</code>
            </li>
          ))}
        </ul>
      )}
    </div>
  )
}

function AgentText({ message, kind }: { message: ChatMessage; kind: AgentKind }) {
  return (
    <div className="agent-message">
      <span className="agent-byline"><Avatar kind={kind} size={22} /><b>{KIND_NAMES[kind]}</b><span className="time">· {clockTime(message.createdAt)}</span></span>
      <p className="agent-text">{message.text}</p>
    </div>
  )
}

const SPEC_STATUS: Record<string, [string, string]> = {
  open: ['Needs approval', 'need'], starting: ['Starting', 'build'], started: ['Approved', 'done'], applied: ['Approved', 'done'], dismissed: ['Replaced', 'idle'],
}

function SpecCard({ message, info }: { message: ChatMessage; info: SpecInfo }) {
  const { criteria, version } = info
  const run = useApp((state) => state.run)
  const session = useApp(selectFocus)
  const [text, setText] = useState<string | null>(null)
  const [runPending, busy] = usePendingAction()
  const [label, tone] = SPEC_STATUS[message.status ?? 'open'] ?? SPEC_STATUS.open
  const toggle = async () => {
    if (text !== null) {
      setText(null)
      return
    }
    try {
      const data = await session!.connection.readFile('specDraft', `${message.projectId}/${message.taskId}`)
      setText(new TextDecoder().decode(data).replace(/^---\n[\s\S]*?\n---\n/, '').trim())
    } catch (error) {
      useApp.getState().showNotice(`Couldn’t open the spec: ${(error as Error).message}`)
    }
  }
  const approve = async () => {
    await runPending(() => run((commands) => commands.approveSpec(message.taskId, info.draftId), 'Couldn’t approve the spec'), (result) => result !== undefined)
  }
  return (
    <section className="card" aria-label={`Spec ${message.title ?? ''}`}>
      <span className="card-title">
        <span>Spec · {message.title ?? 'Untitled'}</span>
        <span className={`pill bg-${tone} tone-${tone}`}>{label}</span>
      </span>
      {info.projectName && <div className="kv"><span>Project</span><span>in {specTargetLabel(info)}</span></div>}
      <div className="kv"><span>Version</span><span>v{version}</span></div>
      <div className="kv"><span>Done when</span><span>{criteria} acceptance criteri{criteria === 1 ? 'on' : 'a'}</span></div>
      {info.workers && <SpecWorkers workers={info.workers} />}
      <SpecQuickView brief={info.brief} criteria={info.criteriaText ?? []} />
      {text !== null && <pre className="spec-text">{text}</pre>}
      <div className="card-actions">
        {message.status === 'open' && (
          <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={approve}>Approve & start</button>
        )}
        <button type="button" className="button" aria-expanded={text !== null} onClick={toggle}>{text !== null ? 'Hide spec' : 'Read spec'}</button>
      </div>
      {message.status === 'open' && <p className="muted-text">To change it, say what to change below.</p>}
    </section>
  )
}

function SpecWorkers({ workers }: { workers: SpecWorkerArgs[] }) {
  return (
    <ul className="spec-workers" aria-label="Crew and models">
      {workers.map((worker, index) => (
        <li key={index} className="spec-worker">
          <span className="spec-worker-head">
            <span className="spec-worker-name">{worker.name}</span>
            <span className="spec-worker-role">{worker.role}</span>
            {worker.model && <span className="spec-worker-model">{worker.model}</span>}
          </span>
          {worker.model_reason && <span className="spec-worker-reason">{worker.model_reason}</span>}
        </li>
      ))}
    </ul>
  )
}

function SpecQuickView({ brief, criteria }: { brief?: string; criteria: string[] }) {
  const [open, setOpen] = useState(false)
  const id = useId()
  if (!brief && criteria.length === 0) return null
  return (
    <div className="quick-view">
      <button type="button" className="quick-view-toggle" aria-expanded={open} aria-controls={id} onClick={() => setOpen(!open)}>
        <Icon name="chevronDown" size={16} />Quick view
      </button>
      <div id={id} className="quick-view-body" hidden={!open}>
        {brief && <p className="quick-view-brief">{brief}</p>}
        {criteria.length > 0 && <ul className="quick-view-criteria">{criteria.map((text, index) => <li key={index}>{text}</li>)}</ul>}
      </div>
    </div>
  )
}

function ProposalCard({ message }: { message: ChatMessage }) {
  const [label, tone] = SPEC_STATUS[message.status ?? 'open'] ?? SPEC_STATUS.open
  return (
    <section className="card" aria-label={`Proposal ${message.title ?? ''}`}>
      <span className="card-title"><span>{message.title ?? 'Proposed run'}</span><span className={`pill bg-${tone} tone-${tone}`}>{label}</span></span>
      {message.workflow && <div className="kv"><span>Workflow</span><span>{workflowTitle(message.workflow)}</span></div>}
      <p className="agent-text">{message.text}</p>
      {message.status === 'open' && <p className="muted-text">Answer below to start or change it.</p>}
    </section>
  )
}

const PERMISSION_STATUS: Record<string, [string, string]> = {
  pending: ['Needs you', 'need'], allowed: ['Allowed', 'done'], allowedOnce: ['Allowed once', 'done'], allowedForRun: ['Allowed for run', 'done'], denied: ['Denied', 'stuck'],
}

function PermissionCard({ message }: { message: ChatMessage }) {
  const run = useApp((state) => state.run)
  const [runPending, busy] = usePendingAction()
  const status = message.permissionStatus ?? 'pending'
  const [label, tone] = PERMISSION_STATUS[status] ?? PERMISSION_STATUS.pending
  const answer = async (decision: 'allow' | 'deny') => {
    if (message.permissionRequestId === null) return
    await runPending(
      () => run((commands) => commands.answerPermission(decision, { permissionRequestID: message.permissionRequestId! }), 'Couldn’t answer the permission request'),
      (result) => result !== undefined,
    )
  }
  return (
    <section className="card" aria-label="Permission request">
      <span className="card-title"><span>Permission · {message.capability ?? 'access'}</span><span className={`pill bg-${tone} tone-${tone}`}>{label}</span></span>
      <p className="agent-text">{message.text}</p>
      {status === 'pending' && (
        <div className="card-actions">
          <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={() => answer('allow')}>Allow</button>
          <button type="button" className="button" disabled={busy} onClick={() => answer('deny')}>Deny</button>
        </div>
      )}
    </section>
  )
}

function QuestionCard({ request }: { request: ChatRequest }) {
  const run = useApp((state) => state.run)
  const [text, setText] = useState('')
  const [runPending, busy] = usePendingAction()
  const open = request.status === 'open'
  const answer = async (value: string) => {
    if (!value.trim()) return
    const done = await runPending(() => run(async (commands) => {
      await commands.answerQuestion(request.id, value.trim())
      return true
    }, 'Couldn’t send the answer'), Boolean)
    if (done) setText('')
  }
  const questions = request.questions.length > 0 ? request.questions : [{ question: request.body || request.title, options: [] }]
  return (
    <section className={`card ${open ? 'bg-ready' : ''}`} aria-label="Question from the chat">
      <span className="card-title"><span>{request.title}</span>{open && <span className="pill bg-ready tone-ready">Needs you</span>}</span>
      {questions.map((question, index) => (
        <div key={index} className="section">
          <p className="question-text">{question.question}</p>
          {open && question.options.length > 0 && (
            <div className="options">
              {question.options.map((option) => (
                <button key={option} type="button" className="button small" disabled={busy} aria-busy={busy}
                  onClick={() => answer(questions.length > 1 ? `${question.question}\n${option}` : option)}>{option}</button>
              ))}
            </div>
          )}
        </div>
      ))}
      {open ? (
        <form className="answer-field" onSubmit={(event) => { event.preventDefault(); void answer(text) }}>
          <label className="sr-only" htmlFor={`answer-${request.id}`}>Your answer</label>
          <textarea id={`answer-${request.id}`} rows={1} placeholder="Your answer" value={text} onChange={(event) => setText(event.target.value)} />
          <button type="submit" className="send-button" aria-label="Send answer" disabled={busy || !text.trim()}><Icon name="send" stroke={2.2} /></button>
        </form>
      ) : (
        request.response && <span className="answered">You answered: {request.response}</span>
      )}
    </section>
  )
}

function ApprovalCard({ request }: { request: ChatRequest }) {
  const state = useApp()
  const [runPending, busy] = usePendingAction()
  const target = selectRecords(state).runs.find((candidate) => candidate.id === request.runId)
  const [approvedState, setApprovedState] = useState<string | null>(null)
  const approving = approvedState !== null && approvedState === (target?.engineState ?? '')
  const finishing = approving ? preparing(request.runId!) : request.status !== 'open' && target ? shownFinishProgress(target, runHold(target), selectLive(state)) : null
  const failed = finishing?.phase === 'failed'
  const open = (request.status === 'open' && request.runId !== null && !approving) || failed
  const resolve = async (approved: boolean) => {
    const before = target?.engineState ?? ''
    const done = await runPending(
      () => state.run(async (commands) => { await commands.resolveApproval(request.runId!, approved, undefined, request.id); return true }, 'Couldn’t answer the approval'),
      Boolean,
    )
    if (done !== undefined) setApprovedState(done && approved ? before : null)
  }
  const waiting = request.kind === 'approval' ? ['ready', 'Ready to merge'] : ['need', 'Needs you']
  const [tone, pill] = failed ? ['stuck', 'Couldn’t merge'] : open ? waiting : ['idle', 'Answered']
  return (
    <section className={`card ${open ? `bg-${tone}` : ''}`} aria-label="Approval">
      <span className="card-title"><span>{request.title}</span><span className={`pill bg-${tone} tone-${tone}`}>{pill}</span></span>
      {request.body && <p className="agent-text">{request.body}</p>}
      {finishing && <FinishProgressLine progress={finishing} />}
      {open && (
        <div className="card-actions">
          <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={() => resolve(true)}>Approve</button>
          <button type="button" className="button" disabled={busy} onClick={() => resolve(false)}>Reject</button>
        </div>
      )}
    </section>
  )
}

function preparing(runId: number): FinishProgress {
  return { runId, phase: 'preparingDelivery' }
}

function FinishProgressLine({ progress }: { progress: FinishProgress }) {
  const tone = progress.phase === 'failed' ? 'stuck' : progress.phase === 'queued' ? 'done' : 'build'
  return <span className={`task-approval-progress tone-${tone}`} role="status">{finishProgressLabel(progress)}</span>
}

export function TaskApprovalCard({ approval }: { approval: TaskApprovalRef }) {
  const state = useApp()
  const records = selectRecords(state)
  const [runPending, busy] = usePendingAction()
  const [note, setNote] = useState<string | null>(null)
  const [approvedState, setApprovedState] = useState<string | null>(null)
  const run = records.runs.find((candidate) => candidate.id === approval.runId)
  if (!run) return null
  const task = records.chats.find((chat) => chat.id === approval.taskId)
  const outcome = taskApprovalState(run, records.steps.filter((step) => step.runId === run.id), approval.stepId)
  const request = records.requests.find((candidate) => candidate.runId === run.id && candidate.kind === 'approval' && candidate.status === 'open')
  const title = task?.title ?? run.title
  const openTask = (
    <button type="button" className="text-link" onClick={() => state.openChat(approval.taskId)}>Open task</button>
  )
  const approving = approvedState === run.engineState
  const finishing = approving ? preparing(run.id) : shownFinishProgress(run, runHold(run), selectLive(state))
  const failed = finishing?.phase === 'failed'
  if (outcome.kind !== 'waiting' && !failed && !approving) {
    const [tone, icon, label] = outcome.kind === 'changesRequested' ? ['idle', '↩', 'Changes requested']
      : outcome.merged ? ['done', '✓', 'Approved · merged']
      : outcome.error ? ['stuck', '✗', `Merge failed: ${outcome.error}`] : ['build', '✓', `Approved · ${finishing ? finishProgressLabel(finishing) : 'merging…'}`]
    return (
      <section className="task-approval-outcome" aria-label={`Approval for ${title}`}>
        <span className={`tone-${tone}`} aria-hidden="true">{icon}</span>
        <span className="task-approval-text"><b>{title}</b> <span className={`tone-${tone}`} role="status">{label}</span></span>
        {openTask}
      </section>
    )
  }
  const resolve = async (approved: boolean) => {
    const before = run.engineState
    const trimmed = note?.trim() || undefined
    const done = await runPending(() => state.run(async (commands) => {
      await commands.resolveApproval(run.id, approved, approved ? undefined : trimmed, request?.id)
      return true
    }, 'Couldn’t answer the approval'), Boolean)
    if (done === undefined) return
    if (done) setNote(null)
    setApprovedState(done && approved ? before : null)
  }
  const tone = failed ? 'stuck' : 'ready'
  return (
    <section className={`card bg-${tone}`} aria-label={`Approval for ${title}`}>
      <span className="card-title"><span>{request?.title ?? runHoldTitle(run)}</span><span className={`pill bg-${tone} tone-${tone}`}>{failed ? 'Couldn’t merge' : 'Ready to merge'}</span></span>
      <span className="task-approval-task"><span>{title}</span> · {openTask}</span>
      {request?.body && <p className="agent-text">{request.body}</p>}
      {finishing && <FinishProgressLine progress={finishing} />}
      {approving ? null : note === null ? (
        <div className="card-actions">
          <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={() => resolve(true)}>Approve & merge into {run.baseBranch ?? 'main'}</button>
          <button type="button" className="button" disabled={busy} onClick={() => setNote('')}>Request changes</button>
        </div>
      ) : (
        <form className="task-approval-changes" onSubmit={(event) => { event.preventDefault(); void resolve(false) }}>
          <label className="sr-only" htmlFor={`changes-${approval.stepId}`}>What should change?</label>
          <textarea id={`changes-${approval.stepId}`} rows={2} placeholder="What should change?" value={note} onChange={(event) => setNote(event.target.value)} />
          <div className="card-actions">
            <button type="submit" className="button primary" disabled={busy} aria-busy={busy}>Request changes</button>
            <button type="button" className="button" disabled={busy} onClick={() => setNote(null)}>Cancel</button>
          </div>
        </form>
      )}
    </section>
  )
}

function runHoldTitle(run: { engineState: string }): string {
  try {
    return (JSON.parse(run.engineState) as { hold?: { message?: string } }).hold?.message ?? 'Approve the work'
  } catch {
    return 'Approve the work'
  }
}

function ProblemCard({ request }: { request: ChatRequest }) {
  const open = request.status === 'open'
  return (
    <section className={`card ${open ? 'bg-stuck' : ''}`} aria-label="Problem">
      <span className="card-title"><span>{request.title}</span>{open && <span className="pill bg-stuck tone-stuck">Stuck</span>}</span>
      {request.body && <p className="agent-text">{request.body}</p>}
      {open && <p className="muted-text">Tell the Pilot how to continue, or retry it from the Mac.</p>}
    </section>
  )
}

function EventRows({ events }: { events: RunEvent[] }) {
  const state = useApp()
  return (
    <div className="events">
      {events.map((event) => (
        <button key={event.id} type="button" className="event-row hover" onClick={() => { state.setDetailsTab('log'); state.setDrawer('right') }}>
          <Avatar kind={event.kind} name={event.agent?.name} size={26} busy={event.tone === 'build'} />
          <span className="body">
            <span className="title">{event.title}</span>
            <span className={`sub tone-${event.tone}`}>{event.detail}</span>
          </span>
          <Icon name="chevronRight" size={16} stroke={2} />
        </button>
      ))}
    </div>
  )
}

export function DiffCounts({ added, deleted }: { added: number; deleted: number }) {
  return (
    <span className="mono" aria-label={`${added} lines added, ${deleted} removed`}>
      <span className="tone-done">+{added}</span> <span className="tone-danger">−{deleted}</span>
    </span>
  )
}

function ReviewCard({ summary }: { summary: ChatSummary }) {
  const state = useApp()
  const records = selectRecords(state)
  const review = reviewReady(records, summary)!
  const diff = selectDiff(state, review.run.id)
  useEffect(() => state.loadDiff(review.run.id), [review.run.id])
  const checks = chatChecks(review.run, records.steps, summary.hold, summary.workers.length > 0)
  const files = diff?.status === 'ready' ? diff.diff.paths.length : review.run.filesChanged ?? 0
  const passed = checks.state.kind === 'passed'
  return (
    <section className="review-card" aria-label="Ready for your review">
      <span className="eyebrow"><span aria-hidden="true" />Ready for your review</span>
      <span className="summary">{review.summary ?? review.run.title}</span>
      <span className="facts">
        {diff?.status === 'ready' && <DiffCounts added={diff.diff.added} deleted={diff.diff.deleted} />}
        {diff?.status === 'ready' && '·'}
        <span>{plural(files, 'file')}</span>
        {checks.rows.length > 0 && <>· <span className={passed ? 'tone-done' : 'tone-stuck'}>checks {checks.rows.filter((row) => row.status === 'passed').length}/{checks.rows.length} {passed ? '✓' : '✕'}</span></>}
        {checks.rows.length === 0 && checks.state.kind !== 'waitingForWorkers' && <>· <span>{checksLabel(checks)}</span></>}
      </span>
      <div className="actions">
        <button type="button" className="button primary grow" onClick={() => state.setReviewing(true)}>Review changes</button>
      </div>
    </section>
  )
}

const IMAGE_TYPES = ['image/png', 'image/jpeg', 'image/gif', 'image/webp']

function Composer({ summary, onComposed }: { summary: ChatSummary | null; onComposed: () => void }) {
  const owner = summary ? ownerTitle(summary) : KIND_NAMES.commander
  const state = useApp()
  const [text, setText] = useState('')
  const [attachments, setAttachments] = useState<ChatAttachment[]>([])
  const [busy, setBusy] = useState(false)
  const [selected, setSelected] = useState(0)
  const fileInput = useRef<HTMLInputElement>(null)
  const textarea = useRef<HTMLTextAreaElement>(null)
  const suggestions = slashSuggestions(text, summary ? canClear(summary.chat) : false)
  const records = selectRecords(state)
  const projectID = summary?.project.id ?? state.composingProjectID ?? state.projectFilter ?? visibleProjects(records)[0]?.id ?? null
  const canSend = (text.trim().length > 0 || attachments.length > 0) && !busy && projectID !== null && !selectFocusOffline(state)

  const send = async () => {
    if (!canSend) return
    setBusy(true)
    const message = text.trim()
    const command = attachments.length === 0 ? slashCommand(message) : undefined
    const ok = await state.run(async (commands) => {
      if (command === CLEAR_COMMAND) {
        await clearChat(commands)
      } else if (command) {
        await rerunOnboarding(commands)
      } else if (summary) {
        await commands.sendChat(summary.chat.id, message, attachments)
      } else {
        const chat = await selectFocus(state)!.connection.send<{ id: number }>('chat.create', { projectID, text: message, attachments })
        if (chat?.id) state.openChat(chat.id)
        onComposed()
      }
      return true
    }, command === CLEAR_COMMAND ? 'Couldn’t clear the chat' : command ? 'Couldn’t restart onboarding' : 'Couldn’t send the message')
    if (ok) {
      setText('')
      setAttachments([])
    }
    setBusy(false)
  }

  const clearChat = async (commands: Commands) => {
    if (!summary) throw new Error('There’s nothing to clear yet.')
    if (!canClear(summary.chat)) throw new Error('/clear works only in a project’s Commander chat or a General chat, not in a task’s Pilot chat.')
    await commands.clearChat(summary.chat.id)
  }

  const rerunOnboarding = async (commands: Commands) => {
    if (summary) {
      if (summary.project.host) throw new Error('Remote projects can’t be onboarded with the Commander.')
      await commands.rerunOnboarding(summary.chat.id)
      return
    }
    const project = records.projects.find((item) => item.id === projectID)
    if (!project || project.host) throw new Error('Remote projects can’t be onboarded with the Commander.')
    const chat = await commands.createEmptyChat(project.id, `Set up ${project.name}`)
    try {
      await commands.rerunOnboarding(chat.id)
    } catch (error) {
      await commands.deleteChat(chat.id).catch(() => undefined)
      throw error
    }
    state.openChat(chat.id)
    onComposed()
  }

  const pick = (command: SlashCommand) => {
    setText(`${command.title} `)
    setSelected(0)
    textarea.current?.focus()
  }

  const navigate = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    if (suggestions.length === 0) return false
    if (event.key === 'Enter' && slashCommand(text)) return false
    const index = Math.min(selected, suggestions.length - 1)
    if (event.key === 'ArrowDown') setSelected((index + 1) % suggestions.length)
    else if (event.key === 'ArrowUp') setSelected((index - 1 + suggestions.length) % suggestions.length)
    else if (event.key === 'Tab' || (event.key === 'Enter' && !event.shiftKey)) pick(suggestions[index])
    else return false
    event.preventDefault()
    return true
  }

  const attach = async (files: FileList | null) => {
    for (const file of Array.from(files ?? [])) {
      if (!IMAGE_TYPES.includes(file.type) || file.size > 5 * 1024 * 1024) {
        state.showNotice(`Couldn’t attach ${file.name}: use a PNG, JPEG, GIF or WebP image under 5 MB.`)
        continue
      }
      const data = toBase64(new Uint8Array(await file.arrayBuffer()))
      setAttachments((current) => [...current, { image: { id: newUUID(), mediaType: file.type, fileName: file.name, data } }])
    }
  }

  const chat = summary?.chat
  return (
    <div className="composer">
      <div className="composer-inner">
        {suggestions.length > 0 && <SlashCommandList commands={suggestions} selected={Math.min(selected, suggestions.length - 1)} onPick={pick} />}
        <form className="composer-box" onSubmit={(event) => { event.preventDefault(); void send() }}>
          <IconButton label="Attach an image" icon="attach" onClick={() => fileInput.current?.click()} />
          <input ref={fileInput} type="file" accept={IMAGE_TYPES.join(',')} multiple hidden onChange={(event) => { void attach(event.target.files); event.target.value = '' }} />
          <div style={{ flex: 1, minWidth: 0 }}>
            {attachments.length > 0 && (
              <div className="attachments">
                {attachments.map((attachment) => 'image' in attachment && (
                  <span key={attachment.image.id} className="attachment">
                    <span>{attachment.image.fileName}</span>
                    <button type="button" aria-label={`Remove ${attachment.image.fileName}`} onClick={() => setAttachments((current) => current.filter((item) => item !== attachment))}>
                      <Icon name="close" size={14} />
                    </button>
                  </span>
                ))}
              </div>
            )}
            <label>
              <span className="sr-only">{`Message the ${owner}`}</span>
              <textarea ref={textarea} rows={1} placeholder={`Message the ${owner}`} value={text}
                aria-autocomplete="list" aria-expanded={suggestions.length > 0} aria-controls={suggestions.length > 0 ? 'slash-commands' : undefined}
                onChange={(event) => {
                  setText(event.target.value)
                  setSelected(0)
                  event.target.style.height = 'auto'
                  event.target.style.height = `${Math.min(event.target.scrollHeight, 160)}px`
                }}
                onKeyDown={(event) => {
                  if (navigate(event)) return
                  if (event.key === 'Enter' && !event.shiftKey && !('ontouchstart' in window)) {
                    event.preventDefault()
                    void send()
                  }
                }} />
            </label>
          </div>
          <button type="submit" className="send-button" aria-label="Send" disabled={!canSend}><Icon name="send" stroke={2.2} /></button>
        </form>
        <div className="composer-meta">
          <span><Icon name="workflow" size={13} />{workflowTitle(chat?.workflow ?? summary?.latestRun?.workflow)}</span>
          <span>
            {modelTitle(chat?.chatModel, selectLive(state).agyModels)}
            {modelSupportsEffort(chat?.chatModel) && <> · {effortTitle(chat?.chatEffort)}</>}
          </span>
        </div>
      </div>
    </div>
  )
}

function SlashCommandList({ commands, selected, onPick }: { commands: SlashCommand[]; selected: number; onPick: (command: SlashCommand) => void }) {
  return (
    <div className="slash-commands" id="slash-commands" role="listbox" aria-label="Commands">
      <div className="slash-title">Commands</div>
      {commands.map((command, index) => (
        <button key={command.id} type="button" role="option" aria-selected={index === selected}
          className={index === selected ? 'slash-command selected' : 'slash-command'}
          onMouseDown={(event) => event.preventDefault()} onClick={() => onPick(command)}>
          <span className="mono">{command.title}</span>
          <span className="slash-description">{command.description}</span>
        </button>
      ))}
    </div>
  )
}
