import { useState } from 'react'
import { modelTitle } from '../format'
import type { ChatRequest } from '../records'
import { selectRecords, useApp } from '../store'
import { usePendingAction } from '../ui'
import type { PlanWorker } from '../thread'
import { crewChoices, heldPlan, planModels, planWorkers, withModels } from '../thread'

export function PlanApprovalCard({ request }: { request: ChatRequest }) {
  const state = useApp()
  const records = selectRecords(state)
  const proposed = request.runId === null ? null : heldPlan(records.steps, request.runId)
  const [models, setModels] = useState<Record<string, string>>({})
  const [runPending, busy] = usePendingAction()
  const open = request.status === 'open' && request.runId !== null
  if (!proposed) return <PlainPlanCard request={request} open={open} />
  const plan = withModels(proposed, models)
  const choices = crewChoices(plan)
  const approve = async () => {
    const chosen = planModels(plan)
    await runPending(() => state.run(
      (commands) => commands.approvePlan(request.runId!, plan, request.id, Object.keys(chosen).length > 0 ? chosen : undefined),
      'Couldn’t approve the plan',
    ), (result) => result !== undefined)
  }
  return (
    <section className={`card ${open ? 'bg-need' : ''}`} aria-label="Plan approval">
      <span className="card-title">
        <span>{request.title}</span>
        <span className={`pill ${open ? 'bg-need tone-need' : 'bg-idle tone-idle'}`}>{open ? 'Needs you' : 'Answered'}</span>
      </span>
      {plan.summary && <p className="lead-text">{plan.summary}</p>}
      <ul className="plan-workers" aria-label="Workers">
        {planWorkers(plan).map((worker) => (
          <PlanWorkerRow key={worker.id} worker={worker} choices={choices} disabled={!open || busy}
            choose={(model) => setModels((current) => ({ ...current, [worker.id]: model }))} />
        ))}
      </ul>
      {open && (
        <div className="card-actions">
          <button type="button" className="button primary" disabled={busy || plan.tasks.length === 0} aria-busy={busy} onClick={approve}>Approve</button>
        </div>
      )}
    </section>
  )
}

function PlanWorkerRow({ worker, choices, disabled, choose }: { worker: PlanWorker; choices: string[]; disabled: boolean; choose: (model: string) => void }) {
  return (
    <li className="plan-worker">
      <span className="plan-worker-text">
        <span className="plan-worker-title"><span className="plan-worker-kind">{worker.kind === 'builder' ? 'Builder' : 'Checker'}</span> {worker.title}</span>
        {worker.reason && <span className="plan-worker-reason">{worker.reason}</span>}
      </span>
      {choices.length > 0 ? (
        <span className="plan-model-switch" role="radiogroup" aria-label={`Model for ${worker.title}`}>
          {choices.map((model) => (
            <button key={model} type="button" role="radio" aria-checked={worker.model === model} disabled={disabled}
              className={`plan-model ${worker.model === model ? 'selected' : ''}`} onClick={() => choose(model)}>
              {modelTitle(model)}
            </button>
          ))}
        </span>
      ) : (
        worker.model && <span className="plan-model selected">{modelTitle(worker.model)}</span>
      )}
    </li>
  )
}

function PlainPlanCard({ request, open }: { request: ChatRequest; open: boolean }) {
  return (
    <section className={`card ${open ? 'bg-need' : ''}`} aria-label="Plan approval">
      <span className="card-title">
        <span>{request.title}</span>
        <span className={`pill ${open ? 'bg-need tone-need' : 'bg-idle tone-idle'}`}>{open ? 'Needs you' : 'Answered'}</span>
      </span>
      {request.body && <p className="lead-text">{request.body}</p>}
    </section>
  )
}
