import { useEffect } from 'react'
import type { ChatSummary } from '../chats'
import { STAGE_TONE, stageLabel } from '../chats'
import { elapsed, clockTime } from '../format'
import { recordIndexes } from '../records'
import { selectRecords, useApp } from '../store'
import { STAGE_NAMES, chatBranch, chatChecks, isRunActive, stageIndex } from '../thread'
import { useTick } from '../tick'
import { Icon } from '../ui'
import { RunAppCard } from './CommanderPane'
import { DeleteTask } from './DeleteTask'
import { ChangesSection } from './task/ChangesSection'
import { ChecksSection } from './task/ChecksSection'
import { CriteriaSection } from './task/CriteriaSection'
import { WorkersSection } from './task/WorkersSection'

const EMPTY_STEPS: never[] = []

function Elapsed({ since, until }: { since: Date; until: Date | null }) {
  useTick(until === null)
  return <>{elapsed(since, until ?? new Date())}</>
}

export function TaskPane({ summary }: { summary: ChatSummary }) {
  const run = summary.latestRun
  const steps = useApp((state) => (run ? recordIndexes(selectRecords(state)).stepsByRun.get(run.id) ?? EMPTY_STEPS : EMPTY_STEPS))
  const loadDiff = useApp((state) => state.loadDiff)
  useEffect(() => {
    if (run) loadDiff(run.id, isRunActive(run))
  }, [run?.id, run?.status, run?.linesChanged, loadDiff])
  const current = stageIndex(summary.stage, run !== null)
  const tone = STAGE_TONE[summary.stage]
  const checks = chatChecks(run, steps, summary.hold, summary.workers.length > 0)
  const branch = chatBranch(summary)
  const started = run?.startedAt ?? summary.chat.createdAt
  return (
    <div className="pane">
      <div className="task-heading">
        <span className="row">
          <span className={`pill bg-${tone} tone-${tone}`}><span className={`pill-dot fill-${tone}`} aria-hidden="true" />{stageLabel(summary.stage, summary.waitingOn)}</span>
          <span className="when">Started {clockTime(started)} · <Elapsed since={started} until={run?.endedAt ?? null} /></span>
        </span>
        <h3>{summary.chat.title || 'New chat'}</h3>
        {summary.taskMachine && <span className="task-machine">Runs on {summary.taskMachine.name}</span>}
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
      {summary.chat.kind === 'task' && <DeleteTask chatID={summary.chat.id} title={summary.chat.title} />}
    </div>
  )
}
