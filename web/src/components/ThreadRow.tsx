import { useEffect, useId, useState } from 'react'
import type { ChatSummary } from '../chats'
import { clockTime, plural } from '../format'
import type { ActivityAction, FinishProgress, SpecTaskInfo, SpecWorkerArgs, TaskActivityLine } from '../protocol'
import type { AgentKind, Chat, ChatRequest, ChatMessage } from '../records'
import { guardPercent, guardResetLabel, guardWindowTitle, PROVIDER_TITLES } from '../providers'
import { KIND_NAMES, runHold } from '../records'
import { selectDiff, selectFocus, selectLive, selectRecords, useApp } from '../store'
import type { RunEvent, SpecInfo, ThreadItem } from '../thread'
import { chatChecks, checksLabel, finishProgressLabel, reviewReady, shownFinishProgress, specTargetLabel } from '../thread'
import { RepoRatingMessage } from '../screens/RepoRatingCard'
import { Avatar, Icon, usePendingAction } from '../ui'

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

export function ThreadRow({ item, queued, owner }: { item: ThreadItem; queued: Set<number>; owner: AgentKind }) {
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
    case 'planLimit': return <PlanLimitCard request={item.request} />
    case 'events': return <EventRows events={item.events} />
    case 'activity': return <ActivityLine line={item.line} />
    case 'taskCard': return <TaskCard task={item.task} item={item.item} queued={queued} owner={owner} />
  }
}

function TaskCard({ task, item, queued, owner }: { task: Chat; item: ThreadItem; queued: Set<number>; owner: AgentKind }) {
  const openChat = useApp((state) => state.openChat)
  return (
    <div className="task-card">
      <a className="task-card-header" href={`#chat-${task.id}`} onClick={(event) => { event.preventDefault(); openChat(task.id) }}>{task.title}</a>
      <ThreadRow item={item} queued={queued} owner={owner} />
    </div>
  )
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

function ActivityActionRow({ action, tools, isRunning }: { action: ActivityAction; tools: TaskActivityLine['tools']; isRunning: boolean }) {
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
  open: ['Needs approval', 'need'], starting: ['Starting', 'build'], started: ['Approved', 'done'], applied: ['Approved', 'done'], dismissed: ['Replaced', 'idle'], denied: ['Denied', 'idle'],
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
  const deny = async () => {
    await runPending(() => run((commands) => commands.denySpec(message.taskId, info.draftId), 'Couldn’t deny the spec'), (result) => result !== undefined)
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
      {info.tasks ? <SpecTasks tasks={info.tasks} /> : info.workers && <SpecWorkers workers={info.workers} />}
      <SpecQuickView brief={info.brief} criteria={info.criteriaText ?? []} />
      {text !== null && <pre className="spec-text">{text}</pre>}
      <div className="card-actions">
        {message.status === 'open' && (
          <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={approve}>Approve & start</button>
        )}
        {message.status === 'open' && (
          <button type="button" className="button" disabled={busy} onClick={deny} title="Close this spec without starting a task">Deny</button>
        )}
        <button type="button" className="button" aria-expanded={text !== null} onClick={toggle}>{text !== null ? 'Hide spec' : 'Read spec'}</button>
      </div>
      {message.status === 'open' && <p className="muted-text">To change it, say what to change below.</p>}
    </section>
  )
}

function SpecTasks({ tasks }: { tasks: SpecTaskInfo[] }) {
  const titles = new Map(tasks.map((task) => [task.key, task.title]))
  return (
    <ul className="spec-tasks" aria-label="Roadmap tasks">
      {tasks.map((task) => (
        <li key={task.key} className="spec-task">
          <span className="spec-task-title">{task.title}</span>
          {task.brief && <p className="spec-task-brief">{task.brief}</p>}
          <span className="spec-task-depends">
            {task.dependsOn.length > 0 ? `Depends on ${task.dependsOn.map((key) => titles.get(key) ?? key).join(', ')}` : 'Starts right away'}
          </span>
          {task.workers.length > 0 && <SpecWorkers workers={task.workers} />}
        </li>
      ))}
    </ul>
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
      () => state.run(async (commands) => {
        if (request.kind === 'gate') await commands.resolveGates(request.runId!, approved, request.id)
        else await commands.resolveApproval(request.runId!, approved, undefined, request.id)
        return true
      }, 'Couldn’t answer the approval'),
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
          <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={() => resolve(true)}>{request.kind === 'gate' ? 'Allow and continue' : 'Approve'}</button>
          <button type="button" className="button" disabled={busy} onClick={() => resolve(false)}>{request.kind === 'gate' ? 'Ask for an alternative' : 'Reject'}</button>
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

function PlanLimitCard({ request }: { request: ChatRequest }) {
  const state = useApp()
  const [runPending, busy] = usePendingAction()
  const target = selectRecords(state).runs.find((candidate) => candidate.id === request.runId)
  const hold = target ? runHold(target) : null
  const guard = hold?.reason === 'plan_limit' ? hold.planLimit : undefined
  const open = request.status === 'open' && request.runId !== null
  const resolve = (action: 'continue' | 'fail') => runPending(
    () => state.run(async (commands) => { await commands.resolveHold(request.runId!, action); return true }, 'Couldn’t answer the plan limit'),
    Boolean,
  )
  const reset = guard ? guardResetLabel(guard) : null
  return (
    <section className={`card ${open ? 'bg-need' : ''}`} aria-label="Plan limit">
      <span className="card-title"><span>{request.title}</span><span className={`pill ${open ? 'bg-need tone-need' : 'bg-idle tone-idle'}`}>{open ? 'Paused' : 'Answered'}</span></span>
      {guard && (
        <dl className="limit-facts">
          <div><dt>Provider</dt><dd>{PROVIDER_TITLES[guard.provider]}</dd></div>
          <div><dt>Window</dt><dd>{guardWindowTitle(guard)}</dd></div>
          <div><dt>Used</dt><dd>{guardPercent(guard)}%</dd></div>
          {reset && <div><dt>Resets</dt><dd>{reset}</dd></div>}
        </dl>
      )}
      {request.body && <p className="agent-text">{request.body}</p>}
      {open && (
        <div className="card-actions">
          <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={() => resolve('continue')}>Resume anyway</button>
          <button type="button" className="button" disabled={busy} onClick={() => resolve('fail')}>Fail</button>
        </div>
      )}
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

export function ReviewCard({ summary }: { summary: ChatSummary }) {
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
