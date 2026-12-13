import { useEffect, useState } from 'react'
import type { ChatSummary } from '../../chats'
import type { CriterionResult, CriterionStatus } from '../../protocol'
import { selectFocus, useApp } from '../../store'
import { Icon } from '../../ui'

export function CriteriaSection({ summary }: { summary: ChatSummary }) {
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

const CRITERION_ICON: Record<CriterionStatus, 'check' | 'cross' | 'alert' | null> = { pass: 'check', fail: 'cross', notVerified: 'alert', pending: null }
const CRITERION_TONE: Record<CriterionStatus, string> = { pass: 'done', fail: 'stuck', notVerified: 'need', pending: 'text2' }
const CRITERION_LABEL: Record<CriterionStatus, string> = { pass: 'passed', fail: 'failed', notVerified: 'not verified', pending: 'pending' }
