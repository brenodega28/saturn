import type { ChatSummary } from '../../chats'
import { duration, plural } from '../../format'
import type { ReviewPin } from '../../records'
import { selectRecords, useApp } from '../../store'
import type { ChatChecks } from '../../thread'
import { checksLabel } from '../../thread'
import { Icon } from '../../ui'
import { Screenshots } from './Screenshots'

export function ChecksSection({ summary, checks }: { summary: ChatSummary; checks: ChatChecks }) {
  const allPins = useApp((state) => selectRecords(state).pins)
  const allEvidence = useApp((state) => selectRecords(state).evidence)
  const runID = summary.latestRun?.id
  const pins = allPins.filter((pin) => pin.runId === runID && pin.status === 'open')
  const shots = allEvidence.filter((item) => item.runId === runID && item.kind === 'screenshot')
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
