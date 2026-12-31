import { useId, useState } from 'react'
import { clockTime } from '../format'
import { recordIndexes } from '../records'
import type { ChatRequest } from '../records'
import { selectRecords, useApp } from '../store'
import type { GateFindingView } from '../thread'
import { gateFindings } from '../thread'
import { Icon, usePendingAction } from '../ui'
import { StopButton, useStopTask } from './SpecCard'

export type GateState = 'folded' | 'open' | 'allowed' | 'stopped'

export function gateState(open: boolean, stopped: boolean, expanded: boolean): GateState {
  if (!open) return 'allowed'
  if (stopped) return 'stopped'
  return expanded ? 'open' : 'folded'
}

function fallbackFinding(request: ChatRequest): GateFindingView[] {
  if (!request.body) return []
  return [{ kind: 'other', severity: 'blocking', title: request.title, detail: request.body, files: [] }]
}

export function summaryLabel(findings: GateFindingView[]): string {
  const decisions = findings.filter((finding) => finding.severity === 'blocking').length
  const warnings = findings.length - decisions
  const parts = [decisions > 0 ? `${decisions} decision${decisions === 1 ? '' : 's'}` : null, warnings > 0 ? `${warnings} warning${warnings === 1 ? '' : 's'}` : null]
  return `${findings.length} finding${findings.length === 1 ? '' : 's'} · ${parts.filter(Boolean).join(', ')}`
}

function FindingBar({ value, limit }: { value: number; limit: number }) {
  const scale = Math.max(value, limit) * 1.15 || 1
  return (
    <span className="finding-bar-wrap">
      <span className="finding-bar" role="img" aria-label={`${value} of limit ${limit}`}>
        <span className={`finding-fill${value > limit ? ' over' : ''}`} style={{ width: `${Math.min(100, (value / scale) * 100)}%` }} />
        <span className="finding-limit" style={{ left: `${(limit / scale) * 100}%` }} />
      </span>
      <span className="finding-numbers">{value} / limit {limit}</span>
    </span>
  )
}

function FindingRow({ finding }: { finding: GateFindingView }) {
  const decide = finding.severity === 'blocking'
  return (
    <li className="finding">
      <span className="finding-head">
        <span className={`finding-kind ${decide ? 'decide' : 'warn'}`}>{decide ? 'Decide' : 'Warning'}</span>
        <b className="finding-title">{finding.title}</b>
        {finding.agentName && <span className="finding-agent">{finding.agentName}</span>}
      </span>
      {finding.detail && <p className="finding-detail">{finding.detail}</p>}
      {finding.value !== undefined && finding.limit !== undefined && <FindingBar value={finding.value} limit={finding.limit} />}
      {finding.files.length > 0 && (
        <span className="finding-files">
          {finding.files.map((file, index) => (
            <code key={index} className="file-chip">{file.path}{file.note && <span className="file-note">{file.note}</span>}</code>
          ))}
        </span>
      )}
    </li>
  )
}

const EMPTY_STEPS: never[] = []

export function GateCard({ request }: { request: ChatRequest }) {
  const runAction = useApp((state) => state.run)
  const stoppedAt = useApp((state) => (request.taskId !== null ? recordIndexes(selectRecords(state)).chatById.get(request.taskId)?.stoppedAt ?? null : null))
  const runSteps = useApp((state) => (request.runId !== null ? recordIndexes(selectRecords(state)).stepsByRun.get(request.runId) ?? EMPTY_STEPS : EMPTY_STEPS))
  const [runPending, busy] = usePendingAction()
  const [expanded, setExpanded] = useState(false)
  const detailsID = useId()
  const [stop, stopBusy] = useStopTask(request.taskId)
  const open = request.status === 'open' && request.runId !== null
  const current = gateState(open, stoppedAt !== null, expanded)
  const reported = [...runSteps]
    .sort((a, b) => b.id - a.id)
    .map((step) => gateFindings(step.output))
    .find((findings) => findings.length > 0)
  const findings = reported ?? fallbackFinding(request)
  const decisions = findings.filter((finding) => finding.severity === 'blocking').length
  const warnings = findings.length - decisions
  const resolve = async (approved: boolean) => {
    await runPending(
      () => runAction(async (commands) => {
        await commands.resolveGates(request.runId!, approved, request.id)
        return true
      }, 'Couldn’t answer the approval'),
      Boolean,
    )
  }
  const pill = current === 'allowed'
    ? [`Allowed by you${request.resolvedAt ? ` · ${clockTime(request.resolvedAt)}` : ''}`, 'done']
    : current === 'stopped' ? ['Stopped · waiting for your message', 'idle'] : ['Needs your decision', 'accent']
  const waiting = current === 'folded' || current === 'open'
  return (
    <section className={`card gate-card${waiting ? ' glow' : ' locked'}`} aria-label="Approval" data-state={current}>
      <span className="card-title">
        <span className="gate-eyebrow"><Icon name="alert" size={14} />Gate · after the checks</span>
        <span className={`pill state-pill tone-${pill[1]}`}>{pill[0]}</span>
      </span>
      <h2 className="gate-title">{request.title}</h2>
      {request.body && <p className="agent-text">{request.body}</p>}
      <span className="gate-chips">
        {decisions > 0 && <span className="chip decide">{decisions} to decide</span>}
        {warnings > 0 && <span className="chip warn">{warnings} warning{warnings === 1 ? '' : 's'}</span>}
        <span className="chip pass">Checks passed</span>
      </span>
      {findings.length > 0 && (
        <div className="gate-details">
          <button type="button" className="quick-view-toggle" aria-expanded={expanded} aria-controls={detailsID} onClick={() => setExpanded(!expanded)}>
            <Icon name={expanded ? 'chevronUp' : 'chevronDown'} size={16} />
            <span>Details</span><span className="gate-count">{summaryLabel(findings)}</span><span>{expanded ? 'Hide' : 'Show'}</span>
          </button>
          <ul id={detailsID} className="findings" hidden={!expanded}>
            {findings.map((finding, index) => <FindingRow key={index} finding={finding} />)}
          </ul>
        </div>
      )}
      {current === 'allowed' && <p className="muted-text">You accepted these findings. The Pilot moved on to review.</p>}
      {current === 'stopped' && stoppedAt && <p className="muted-text">Stopped at {clockTime(stoppedAt)}. All agents on this task are paused until you send a message. <b>Reply below ↓</b></p>}
      {waiting && <p className="muted-text">Continue to accept them, or send the work back with these findings.</p>}
      {waiting && (
        <div className="card-actions">
          <StopButton onStop={stop} busy={stopBusy} />
          <button type="button" className="button" disabled={busy} onClick={() => resolve(false)}>Ask for an alternative</button>
          <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={() => resolve(true)}>Allow and continue</button>
        </div>
      )}
    </section>
  )
}
