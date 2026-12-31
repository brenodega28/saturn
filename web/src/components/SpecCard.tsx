import { useId, useState } from 'react'
import type { ChatStage } from '../chats'
import { STAGE_TITLES, STAGE_TONE } from '../chats'
import { clockTime } from '../format'
import type { ChatStatus, SpecTaskInfo, SpecWorkerArgs } from '../protocol'
import type { ChatMessage } from '../records'
import { recordIndexes } from '../records'
import { selectFocus, selectRecords, useApp } from '../store'
import type { SpecInfo } from '../thread'
import { specTargetLabel, workerChanged } from '../thread'
import { Avatar, Icon, usePendingAction } from '../ui'

export const SPEC_STATUS: Record<string, [string, string]> = {
  open: ['Needs approval', 'need'], starting: ['Starting', 'build'], started: ['Approved', 'done'], applied: ['Approved', 'done'], dismissed: ['Replaced', 'idle'], denied: ['Denied', 'idle'],
}

export type SpecState = 'waiting' | 'started' | 'stopped' | 'closed'

export function specState(status: string | undefined, stopped: boolean): SpecState {
  if (status === 'open' || status === undefined) return stopped ? 'stopped' : 'waiting'
  if (status === 'started' || status === 'applied' || status === 'starting') return stopped ? 'stopped' : 'started'
  return 'closed'
}

const STATE_PILL: Record<SpecState, [string, string] | null> = {
  waiting: ['Waiting for your approval', 'accent'],
  started: ['Task started', 'done'],
  stopped: ['Stopped · waiting for your message', 'idle'],
  closed: null,
}

interface ModelTier {
  id: string
  name: string
  bars: number
  price: string
  description: string
  cost: number
}

export const MODEL_TIERS: ModelTier[] = [
  { id: 'opus', name: 'Opus', bars: 3, price: '$$$', description: 'Deepest reasoning, slowest, costs the most', cost: 2.6 },
  { id: 'sonnet', name: 'Sonnet', bars: 2, price: '$$', description: 'Balanced for most building work', cost: 0.9 },
  { id: 'haiku', name: 'Haiku', bars: 1, price: '$', description: 'Fast and cheap for simple, well-defined work', cost: 0.3 },
]

export function modelTier(model: string | undefined): ModelTier | undefined {
  const lower = (model ?? '').toLowerCase()
  return MODEL_TIERS.find((tier) => lower.includes(tier.id))
}

export function specEstimate(workers: SpecWorkerArgs[]): string | null {
  const known = workers.map((worker) => modelTier(worker.model)).filter((tier): tier is ModelTier => tier !== undefined)
  if (known.length === 0) return null
  const low = known.reduce((sum, tier) => sum + tier.cost, 0)
  return `$${low.toFixed(0)}–${(low * 1.6).toFixed(0)}`
}

export function changeCount(workers: SpecWorkerArgs[]): number {
  return workers.filter(workerChanged).length
}

function agentKind(role: string): 'builder' | 'checker' {
  return /review|check|qa|test/i.test(role) ? 'checker' : 'builder'
}

function roleLabel(role: string): string {
  return role.replace(/[-_]/g, ' ')
}

function TierBars({ bars }: { bars: number }) {
  return (
    <span className="tier-bars" aria-hidden="true">
      {[1, 2, 3].map((level) => <span key={level} className={level <= bars ? 'on' : undefined} style={{ height: 4 + level * 3 }} />)}
    </span>
  )
}

interface CrewTarget {
  chatID: number
  draftID?: string
  taskKey?: string
}

function agentOptions(workers: SpecWorkerArgs[]): { role: string; name: string; lead: boolean }[] {
  const options = new Map<string, { role: string; name: string; lead: boolean }>()
  for (const worker of workers) {
    for (const role of [worker.role, worker.leadRole]) {
      if (!role || options.has(role)) continue
      const named = workers.find((candidate) => candidate.role === role)
      options.set(role, { role, name: named?.name ?? roleLabel(role), lead: workers.some((candidate) => candidate.leadRole === role) })
    }
  }
  return [...options.values()]
}

function CrewRow({ worker, index, workers, editable, target, openPicker, setOpenPicker }: {
  worker: SpecWorkerArgs
  index: number
  workers: SpecWorkerArgs[]
  editable: boolean
  target: CrewTarget
  openPicker: string | null
  setOpenPicker: (key: string | null) => void
}) {
  const run = useApp((state) => state.run)
  const [query, setQuery] = useState('')
  const agentKey = `${target.taskKey ?? ''}a${index}`
  const modelKey = `${target.taskKey ?? ''}m${index}`
  const tier = modelTier(worker.model)
  const leadTier = modelTier(worker.leadModel)
  const roleChanged = worker.leadRole !== undefined && worker.role !== worker.leadRole
  const modelChanged = worker.leadModel !== undefined && worker.model !== worker.leadModel
  const options = agentOptions(workers).filter((option) => option.name.toLowerCase().includes(query.toLowerCase()) || option.role.toLowerCase().includes(query.toLowerCase()))
  const send = async (change: { role?: string; model?: string }) => {
    setOpenPicker(null)
    setQuery('')
    await run((commands) => commands.updateSpecWorker({ chatID: target.chatID, ...(target.draftID ? { draftID: target.draftID } : {}), ...(target.taskKey ? { taskKey: target.taskKey } : {}), index, ...change }), 'Couldn’t change the crew')
  }
  const leadName = agentOptions(workers).find((option) => option.role === worker.leadRole)?.name ?? worker.leadRole
  return (
    <li className={`crew-row${openPicker === agentKey || openPicker === modelKey ? ' open' : ''}`}>
      <div className="crew-cell crew-agent">
        <button type="button" className="crew-pick" disabled={!editable} aria-haspopup="listbox" aria-expanded={openPicker === agentKey}
          aria-label={`Agent for ${worker.name}`} onClick={() => setOpenPicker(openPicker === agentKey ? null : agentKey)}>
          <Avatar kind={agentKind(worker.role)} name={worker.name} size={28} />
          <span className="crew-who"><b>{worker.name}</b><span>{roleLabel(worker.role)}</span></span>
          {roleChanged && <span className="changed-dot" role="img" aria-label="Changed by you" title={`Changed by you · the Lead picked ${leadName}`} />}
          {editable && <Icon name="chevronDown" size={14} />}
        </button>
        {openPicker === agentKey && (
          <div className="crew-menu">
            <input type="search" className="crew-search" placeholder="Search agents" aria-label="Search agents" value={query} onChange={(event) => setQuery(event.target.value)} />
            <ul role="listbox" aria-label="Agents">
              {options.map((option) => (
                <li key={option.role} role="option" aria-selected={option.role === worker.role}>
                  <button type="button" onClick={() => send({ role: option.role })}>
                    <Avatar kind={agentKind(option.role)} name={option.name} size={22} />
                    <span className="crew-who"><b>{option.name}</b><span>{roleLabel(option.role)}</span></span>
                    {option.role === worker.leadRole && <span className="lead-badge">Lead’s pick</span>}
                    {option.role === worker.role && <Icon name="check" size={14} stroke={2.4} />}
                  </button>
                </li>
              ))}
            </ul>
            <button type="button" className="crew-menu-foot" onClick={() => setOpenPicker(null)}><Icon name="plus" size={14} />New agent for this project…</button>
          </div>
        )}
      </div>
      <div className="crew-cell crew-model">
        <button type="button" className="crew-pick model" disabled={!editable} aria-haspopup="listbox" aria-expanded={openPicker === modelKey}
          aria-label={`Model for ${worker.name}`} onClick={() => setOpenPicker(openPicker === modelKey ? null : modelKey)}>
          {tier && <TierBars bars={tier.bars} />}
          <span>{tier?.name ?? worker.model ?? 'Default'}</span>
          {tier && <span className="crew-price">{tier.price}</span>}
          {modelChanged && <span className="changed-dot" role="img" aria-label="Changed by you" title={`Changed by you · the Lead picked ${leadTier?.name ?? worker.leadModel}`} />}
          {editable && <Icon name="chevronDown" size={14} />}
        </button>
        {openPicker === modelKey && (
          <div className="crew-menu">
            <ul role="listbox" aria-label="Models">
              {MODEL_TIERS.map((option) => (
                <li key={option.id} role="option" aria-selected={option.id === tier?.id}>
                  <button type="button" onClick={() => send({ model: option.id })}>
                    <TierBars bars={option.bars} />
                    <span className="crew-who"><b>{option.name} <span className="crew-price">{option.price}</span></b><span>{option.description}</span></span>
                    {option.id === leadTier?.id && <span className="lead-badge">Lead’s pick</span>}
                    {option.id === tier?.id && <Icon name="check" size={14} stroke={2.4} />}
                  </button>
                </li>
              ))}
            </ul>
            <p className="crew-menu-note">{worker.name} usually runs on {leadTier?.name ?? tier?.name ?? 'its default model'}. Your pick applies to this task only.</p>
          </div>
        )}
      </div>
      {worker.model_reason && <p className="crew-reason">{worker.model_reason}</p>}
    </li>
  )
}

function Crew({ workers, editable, target }: { workers: SpecWorkerArgs[]; editable: boolean; target: CrewTarget }) {
  const [openPicker, setOpenPicker] = useState<string | null>(null)
  return (
    <ul className="crew-list" aria-label="Crew and models">
      {workers.map((worker, index) => (
        <CrewRow key={index} worker={worker} index={index} workers={workers} editable={editable} target={target} openPicker={openPicker} setOpenPicker={setOpenPicker} />
      ))}
    </ul>
  )
}

const STATUS_STAGE: Record<ChatStatus, ChatStage> = { incoming: 'idle', running: 'building', waitingOnYou: 'needsYou', done: 'done', failed: 'stuck', dismissed: 'dropped' }

export function taskLiveStage(task: Pick<SpecTaskInfo, 'stage' | 'status'>): ChatStage | null {
  if (task.stage && task.stage in STAGE_TITLES) return task.stage as ChatStage
  return task.status ? STATUS_STAGE[task.status] ?? null : null
}

function LiveStagePill({ stage }: { stage: ChatStage }) {
  return <span className={`pill spec-task-stage bg-${STAGE_TONE[stage]} tone-${STAGE_TONE[stage]}`}>{STAGE_TITLES[stage]}</span>
}

function SpecTaskTitle({ task }: { task: SpecTaskInfo }) {
  const openChat = useApp((state) => state.openChat)
  const stage = taskLiveStage(task)
  if (task.taskId === undefined) return <span className="spec-task-title">{task.title}</span>
  const taskID = task.taskId
  return (
    <span className="spec-task-head">
      <button type="button" className="spec-task-open" aria-label={`Open task ${task.title}`} onClick={() => openChat(taskID)}>{task.title}</button>
      {stage && <LiveStagePill stage={stage} />}
    </span>
  )
}

function SpecTasks({ tasks, target }: { tasks: SpecTaskInfo[]; target: CrewTarget }) {
  const titles = new Map(tasks.map((task) => [task.key, task.title]))
  return (
    <ul className="spec-tasks" aria-label="Roadmap tasks">
      {tasks.map((task) => (
        <li key={task.key} className="spec-task">
          <SpecTaskTitle task={task} />
          {task.brief && <p className="spec-task-brief">{task.brief}</p>}
          <span className="spec-task-depends">
            {task.dependsOn.length > 0 ? `Depends on ${task.dependsOn.map((key) => titles.get(key) ?? key).join(', ')}` : 'Starts right away'}
          </span>
          {task.workers.length > 0 && <Crew workers={task.workers} editable={false} target={{ ...target, taskKey: task.key }} />}
        </li>
      ))}
    </ul>
  )
}

function Criteria({ brief, criteria }: { brief?: string; criteria: string[] }) {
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

export function StopButton({ onStop, busy }: { onStop: () => void; busy: boolean }) {
  return (
    <button type="button" className="button stop-button" disabled={busy} onClick={onStop} title="Stop all work on this task and wait for your message">
      <span className="stop-square" aria-hidden="true" />Stop
    </button>
  )
}

export function useStopTask(chatID: number | null) {
  const run = useApp((state) => state.run)
  const [runPending, busy] = usePendingAction()
  const stop = async () => {
    if (chatID === null) return
    await runPending(() => run((commands) => commands.stopTask(chatID), 'Couldn’t stop the task'), (result) => result !== undefined)
  }
  return [stop, busy] as const
}

export function SpecCard({ message, info }: { message: ChatMessage; info: SpecInfo }) {
  const { criteria, version } = info
  const run = useApp((state) => state.run)
  const stoppedAt = useApp((state) => recordIndexes(selectRecords(state)).chatById.get(message.taskId)?.stoppedAt ?? null)
  const [text, setText] = useState<string | null>(null)
  const [runPending, busy] = usePendingAction()
  const [stop, stopBusy] = useStopTask(message.taskId)
  const openChat = useApp((store) => store.openChat)
  const state = specState(message.status ?? undefined, stoppedAt !== null)
  const [label, tone] = STATE_PILL[state] ?? SPEC_STATUS[message.status ?? 'open'] ?? SPEC_STATUS.open
  const workers = info.workers ?? []
  const editable = state === 'waiting'
  const estimate = specEstimate(workers)
  const changes = changeCount(workers)
  const target: CrewTarget = { chatID: message.taskId, ...(info.draftId ? { draftID: info.draftId } : {}) }
  const toggle = async () => {
    if (text !== null) {
      setText(null)
      return
    }
    try {
      const session = selectFocus(useApp.getState())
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
  const locked = state !== 'waiting'
  return (
    <section className={`card spec-card${locked ? ' locked' : ' glow'}`} aria-label={`Spec ${message.title ?? ''}`} data-state={state}>
      <span className="card-title">
        <span>Spec · {message.title ?? 'Untitled'}</span>
        <span className={`pill state-pill tone-${tone}`}>{label}</span>
      </span>
      {info.majorTaskId !== undefined && (
        <div className="kv"><span>Roadmap</span><button type="button" className="link-button spec-major-link" onClick={() => openChat(info.majorTaskId!)}>Major task</button></div>
      )}
      {info.projectName && <div className="kv"><span>Project</span><span>in {specTargetLabel(info)}</span></div>}
      <div className="kv"><span>Version</span><span>v{version}</span></div>
      <div className="kv"><span>Done when</span><span>{criteria} acceptance criteri{criteria === 1 ? 'on' : 'a'}</span></div>
      {workers.length > 0 && <div className="kv"><span>Crew</span><span>{workers.length} agent{workers.length === 1 ? '' : 's'}{estimate ? ` · ${estimate} estimated` : ''}</span></div>}
      {info.tasks ? <SpecTasks tasks={info.tasks} target={target} /> : workers.length > 0 && <Crew workers={workers} editable={editable} target={target} />}
      {editable && workers.length > 0 && !info.tasks && (
        <p className="crew-note">{changes > 0 ? `${changes} change${changes === 1 ? '' : 's'} from the Lead’s picks` : 'These are the Lead’s picks'}</p>
      )}
      <Criteria brief={info.brief} criteria={info.criteriaText ?? []} />
      {text !== null && <pre className="spec-text">{text}</pre>}
      <div className="card-actions">
        {state === 'waiting' && estimate && <span className="estimate">About ${estimate.slice(1)}</span>}
        {state === 'waiting' && <StopButton onStop={stop} busy={stopBusy} />}
        {state === 'waiting' && (
          <button type="button" className="button" disabled={busy} onClick={deny} title="Close this spec without starting a task">Deny</button>
        )}
        {state === 'waiting' && (
          <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={approve}>Approve & start</button>
        )}
        <button type="button" className="button" aria-expanded={text !== null} onClick={toggle}>{text !== null ? 'Hide spec' : 'Read spec'}</button>
      </div>
      {state === 'waiting' && <p className="muted-text">To change it, say what to change below.</p>}
      {state === 'started' && <p className="muted-text"><Icon name="check" size={12} /> Crew locked · change it from the Task tab</p>}
      {state === 'stopped' && stoppedAt && <p className="muted-text">Stopped at {clockTime(stoppedAt)}. Nothing runs until you send a message. <b>Reply below ↓</b></p>}
    </section>
  )
}
