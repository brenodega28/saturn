import { selectRecords, useApp } from '../store'
import type { TaskGateRef } from '../thread'
import { taskGateState } from '../thread'
import { usePendingAction } from '../ui'

export function TaskGateCard({ gate }: { gate: TaskGateRef }) {
  const state = useApp()
  const records = selectRecords(state)
  const [runPending, busy] = usePendingAction()
  const run = records.runs.find((candidate) => candidate.id === gate.runId)
  if (!run) return null
  const title = records.chats.find((chat) => chat.id === gate.taskId)?.title ?? run.title
  const outcome = taskGateState(run, records.steps.filter((step) => step.runId === run.id), gate.stepId)
  const openTask = <button type="button" className="text-link" onClick={() => state.openChat(gate.taskId)}>Open task</button>
  if (outcome !== 'waiting') {
    const [icon, label] = outcome === 'accepted' ? ['✓', 'Accepted'] : ['↩', 'Sent back']
    return (
      <section className="task-approval-outcome" aria-label={`Gates for ${title}`}>
        <span className="tone-need" aria-hidden="true">{icon}</span>
        <span className="task-approval-text"><b>{title}</b> <span className="tone-need" role="status">{label}</span></span>
        {openTask}
      </section>
    )
  }
  const request = records.requests.find((candidate) => candidate.runId === run.id && candidate.kind === 'gate' && candidate.status === 'open')
  const resolve = (proceed: boolean) => runPending(
    () => state.run(async (commands) => { await commands.resolveGates(run.id, proceed, request?.id); return true }, 'Couldn’t answer the gates'),
    Boolean,
  )
  return (
    <section className="card bg-need" aria-label={`Gates for ${title}`}>
      <span className="card-title"><span>{request?.title ?? 'Gate findings need your decision'}</span><span className="pill bg-need tone-need">Needs you</span></span>
      <span className="task-approval-task"><span>{title}</span> · {openTask}</span>
      {request?.body && <p className="agent-text task-gate-findings">{request.body}</p>}
      <div className="card-actions">
        <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={() => resolve(true)}>Allow and continue</button>
        <button type="button" className="button" disabled={busy} onClick={() => resolve(false)}>Ask for an alternative</button>
      </div>
    </section>
  )
}
