import { useCallback, useEffect, useState } from 'react'
import type { ChatSummary } from '../chats'
import { STAGE_TITLES, STAGE_TONE } from '../chats'
import { duration, elapsed, clockTime, formatCost, modelTitle, plural } from '../format'
import type { CriterionResult, CriterionStatus } from '../protocol'
import { toBase64 } from '../protocol'
import { agentKind } from '../records'
import type { Evidence, ReviewPin } from '../records'
import { selectActivity, selectDiff, selectFocus, selectLive, selectRecords, useApp } from '../store'
import type { ChatChecks } from '../thread'
import {
  STAGE_NAMES, WORKER_LABEL, WORKER_TONE, chatBranch, chatChecks, checksLabel, firstLine, isRunActive, stageIndex, workerState,
} from '../thread'
import { Avatar, Icon } from '../ui'
import { RunAppCard } from './CommanderPane'
import { DiffCounts } from './ThreadRow'

const CRITERION_ICON: Record<CriterionStatus, 'check' | 'cross' | 'alert' | null> = { pass: 'check', fail: 'cross', notVerified: 'alert', pending: null }
const CRITERION_TONE: Record<CriterionStatus, string> = { pass: 'done', fail: 'stuck', notVerified: 'need', pending: 'text2' }
const CRITERION_LABEL: Record<CriterionStatus, string> = { pass: 'passed', fail: 'failed', notVerified: 'not verified', pending: 'pending' }

export function TaskPane({ summary }: { summary: ChatSummary }) {
  const state = useApp()
  const records = selectRecords(state)
  const run = summary.latestRun
  useEffect(() => {
    if (run) state.loadDiff(run.id, isRunActive(run))
  }, [run?.id, run?.status, run?.linesChanged])
  const current = stageIndex(summary.stage, run !== null)
  const tone = STAGE_TONE[summary.stage]
  const checks = chatChecks(run, records.steps, summary.hold, summary.workers.length > 0)
  const branch = chatBranch(summary)
  const started = run?.startedAt ?? summary.chat.createdAt
  return (
    <div className="pane">
      <div className="task-heading">
        <span className="row">
          <span className={`pill bg-${tone} tone-${tone}`}><span className={`pill-dot fill-${tone}`} aria-hidden="true" />{STAGE_TITLES[summary.stage]}</span>
          <span className="when">Started {clockTime(started)} · {elapsed(started, run?.endedAt ?? new Date())}</span>
        </span>
        <h3>{summary.chat.title || 'New chat'}</h3>
      </div>
      <ol className="stages" aria-label="Stages">
        {STAGE_NAMES.map((name, index) => {
          const status = index < current ? 'done' : index === current ? 'current' : 'todo'
          return (
            <li key={name} className={status} aria-current={status === 'current' ? 'step' : undefined}
              style={status === 'current' ? { color: `var(--${tone === 'text2' ? 'text' : tone})` } : undefined}>
              <span className="bar" aria-hidden="true" style={status === 'current' ? { background: `var(--${tone === 'text2' ? 'text2' : tone})` } : undefined} />
              {name}<span className="sr-only">, {status === 'done' ? 'done' : status === 'current' ? 'current' : 'not started'}</span>
            </li>
          )
        })}
      </ol>
      <CriteriaSection summary={summary} />
      <WorkersSection summary={summary} />
      <ChangesSection summary={summary} />
      <ChecksSection summary={summary} checks={checks} />
      <div className="list-card" aria-label="Branch and app">
        <div className="list-row">
          <span className="row-icon"><Icon name="branch" size={18} /></span>
          <span className="body">
            <span className="main mono">{branch?.branch ?? 'No branch yet'}</span>
            <span className="sub">{branch ? `from ${branch.base ?? 'main'}` : 'Workers get a branch when they start'}</span>
          </span>
        </div>
      </div>
      <RunAppCard command={summary.project.runCommand} />
    </div>
  )
}

function CriteriaSection({ summary }: { summary: ChatSummary }) {
  const daemonID = useApp((state) => selectFocus(state)?.daemonID)
  const run = summary.latestRun
  const [criteria, setCriteria] = useState<CriterionResult[]>([])
  const [open, setOpen] = useState<Set<number>>(new Set())
  const runID = run?.id
  const stamp = `${run?.status}:${run?.currentStep}`
  useEffect(() => {
    const session = selectFocus(useApp.getState())
    if (runID === undefined || !session) {
      setCriteria([])
      return
    }
    let cancelled = false
    session.commands.runCriteria(runID).then(
      (list) => { if (!cancelled) setCriteria(Array.isArray(list) ? list : []) },
      () => { if (!cancelled) setCriteria([]) },
    )
    return () => { cancelled = true }
  }, [daemonID, runID, stamp])
  if (criteria.length === 0) return null
  const toggle = (index: number) => setOpen((previous) => {
    const next = new Set(previous)
    if (!next.delete(index)) next.add(index)
    return next
  })
  const passed = criteria.filter((item) => item.status === 'pass').length
  return (
    <section className="section" aria-label="Acceptance criteria">
      <h3>Acceptance criteria<span className="aside">{passed}/{criteria.length}</span></h3>
      <ul className="criteria">
        {criteria.map((item, index) => {
          const tone = CRITERION_TONE[item.status]
          const icon = CRITERION_ICON[item.status]
          const expandable = Boolean(item.evidence)
          const expanded = open.has(index)
          return (
            <li key={index} className="criterion">
              <button type="button" className="criterion-head" disabled={!expandable} aria-expanded={expandable ? expanded : undefined} onClick={() => toggle(index)}>
                <span className={`mark bg-${tone} tone-${tone}`} aria-hidden="true">{icon && <Icon name={icon} size={11} stroke={3} />}</span>
                <span className="name">{item.criterion}<span className="sr-only">, {CRITERION_LABEL[item.status]}</span></span>
                {expandable && <Icon name={expanded ? 'chevronDown' : 'chevronRight'} size={14} />}
              </button>
              {expanded && <p className="criterion-evidence">{item.evidence}</p>}
            </li>
          )
        })}
      </ul>
    </section>
  )
}

function useTick(active: boolean) {
  const [, setTick] = useState(0)
  useEffect(() => {
    if (!active) return
    const timer = setInterval(() => setTick((tick) => tick + 1), 1000)
    return () => clearInterval(timer)
  }, [active])
}

function WorkersSection({ summary }: { summary: ChatSummary }) {
  const state = useApp()
  const live = selectLive(state)
  const records = selectRecords(state)
  const activity = selectActivity(state)[summary.chat.id] ?? []
  const loadActivity = state.loadActivity
  const chatID = summary.chat.id
  useEffect(() => { loadActivity(chatID) }, [chatID, summary.workers.length])
  const anyRunning = summary.workers.some((agent) => workerState(agent, live) === 'working')
  useTick(anyRunning)
  return (
    <section className="section" aria-label="Workers">
      <h3>Workers{summary.workers.length > 0 && <span className="aside">{summary.workers.length}</span>}</h3>
      {summary.workers.length === 0 && <p className="muted-text">{summary.latestRun ? 'No workers on this chat yet.' : 'No workers yet.'}</p>}
      {summary.workers.map((agent) => {
        const worker = workerState(agent, live)
        const lines = activity.filter((line) => line.agentId === agent.id)
        const command = lines.flatMap((line) => line.tools).filter((tool) => !tool.isFinished).map((tool) => `${tool.name} ${tool.target}`.trim()).pop()
        const cost = records.usage.filter((entry) => entry.agentId === agent.id).reduce((sum, entry) => sum + entry.costUSD, 0)
        const since = summary.latestRun?.startedAt ?? summary.chat.createdAt
        return (
          <div key={agent.id} className="person worker">
            <Avatar kind={agentKind(agent)} name={agent.name} size={34} busy={worker === 'working'} />
            <span className="body">
              <span className="name">{agent.name}<span className="model">{modelTitle(agent.model, live.agyModels)}</span></span>
              <span className="sub mono">{command ?? (firstLine(agent.task) || agent.branch || '')}</span>
              <span className="sub">{[worker === 'working' ? elapsed(since, new Date()) : null, cost > 0 ? formatCost(cost) : null].filter(Boolean).join(' · ')}</span>
            </span>
            <span className={`state tone-${WORKER_TONE[worker]}`}>{WORKER_LABEL[worker]}</span>
          </div>
        )
      })}
    </section>
  )
}

function ChangesSection({ summary }: { summary: ChatSummary }) {
  const state = useApp()
  const run = summary.latestRun
  const diff = run ? selectDiff(state, run.id) : undefined
  const ready = diff?.status === 'ready' ? diff.diff : undefined
  const paths = ready?.paths ?? []
  const counts = new Map((ready?.files ?? []).map((file) => [file.path, file]))
  const open = () => state.setReviewing(true)
  return (
    <section className="section" aria-label="Changes">
      <h3>
        Changes
        {ready && ready.added + ready.deleted > 0 && <DiffCounts added={ready.added} deleted={ready.deleted} />}
        {paths.length > 0 && <span className="aside">· {plural(paths.length, 'file')}</span>}
      </h3>
      {diff?.status === 'loading' && <p className="muted-text">Loading changes…</p>}
      {diff?.status === 'error' && <p className="muted-text">Couldn’t load the changes: {diff.message}</p>}
      {(!run || (diff?.status === 'ready' && paths.length === 0)) && <p className="muted-text">No changes yet.</p>}
      {paths.length > 0 && (
        <div className="list-card">
          {paths.slice(0, 8).map((path) => {
            const count = counts.get(path)
            return (
              <button key={path} type="button" className="file-row hover" onClick={open}>
                <span title={path}>{path}</span>
                {count && <DiffCounts added={count.added} deleted={count.deleted} />}
              </button>
            )
          })}
          {paths.length > 8 && <button type="button" className="file-row hover more" onClick={open}>{paths.length - 8} more</button>}
        </div>
      )}
    </section>
  )
}

function ChecksSection({ summary, checks }: { summary: ChatSummary; checks: ChatChecks }) {
  const records = selectRecords(useApp())
  const runID = summary.latestRun?.id
  const pins = records.pins.filter((pin) => pin.runId === runID && pin.status === 'open')
  const shots = records.evidence.filter((item) => item.runId === runID && item.kind === 'screenshot')
  const kind = checks.state.kind
  const tone = pins.length > 0 || kind === 'failed' || kind === 'exhausted' ? 'stuck' : kind === 'passed' ? 'done' : kind === 'running' ? 'build' : 'text2'
  const label = pins.length > 0 ? `${plural(pins.length, 'open pin')}` : checksLabel(checks)
  return (
    <section className="section" aria-label="Checks">
      <h3>Checks<span className={`end tone-${tone}`}>{label}</span></h3>
      {pins.length > 0 && <PinList pins={pins} />}
      {checks.rows.length > 0 && (
        <div className="list-card">
          {checks.rows.map((row) => {
            const rowTone = row.status === 'passed' ? 'done' : row.status === 'failed' ? 'stuck' : 'build'
            return (
              <div key={row.name} className="check-row">
                <span className={`mark bg-${rowTone} tone-${rowTone}`} aria-hidden="true"><Icon name={row.status === 'failed' ? 'cross' : 'check'} size={11} stroke={3} /></span>
                <span className="name">{row.name}<span className="sr-only">, {row.status}</span></span>
                <span className="mono">{duration(row.durationSeconds)}</span>
              </div>
            )
          })}
        </div>
      )}
      {shots.length > 0 && <Screenshots shots={shots} />}
    </section>
  )
}

function PinList({ pins }: { pins: ReviewPin[] }) {
  const setReviewing = useApp((state) => state.setReviewing)
  return (
    <div className="list-card" aria-label="Open pins">
      {pins.map((pin) => (
        <button key={pin.id} type="button" className="check-row pin-row" onClick={() => setReviewing(true)}>
          <span className="mark bg-stuck tone-stuck" aria-hidden="true"><Icon name="alert" size={11} stroke={3} /></span>
          <span className="body">
            <span className="name">{pin.title}</span>
            <span className="sub mono">{pin.file}:{pin.startLine}</span>
          </span>
        </button>
      ))}
    </div>
  )
}

function Screenshots({ shots }: { shots: Evidence[] }) {
  const [full, setFull] = useState<Evidence | null>(null)
  return (
    <>
      <div className="thumbs" role="group" aria-label="Screenshots">
        {shots.map((shot) => <Thumbnail key={shot.id} shot={shot} onOpen={() => setFull(shot)} />)}
      </div>
      {full && (
        <div className="lightbox" role="dialog" aria-label={`Screenshot: ${full.title}`}>
          <button type="button" className="lightbox-close" aria-label="Close screenshot" onClick={() => setFull(null)}><Icon name="close" size={20} /></button>
          <ScreenshotImage shot={full} className="lightbox-image" />
        </div>
      )}
    </>
  )
}

function Thumbnail({ shot, onOpen }: { shot: Evidence; onOpen: () => void }) {
  return (
    <button type="button" className="thumb" aria-label={`Open screenshot ${shot.title}`} onClick={onOpen}>
      <ScreenshotImage shot={shot} />
      <span className="thumb-title">{shot.title}</span>
    </button>
  )
}

function ScreenshotImage({ shot, className }: { shot: Evidence; className?: string }) {
  const daemonID = useApp((state) => selectFocus(state)?.daemonID)
  const [source, setSource] = useState<string | null>(null)
  const load = useCallback(() => {
    const session = selectFocus(useApp.getState())
    if (!session) return
    session.connection.readFile('evidence', String(shot.id)).then((bytes) => setSource(`data:image/png;base64,${toBase64(bytes)}`), () => setSource(null))
  }, [shot.id])
  useEffect(load, [daemonID, load])
  return source ? <img src={source} alt={shot.title} className={className} /> : <span className="thumb-empty" aria-hidden="true" />
}
