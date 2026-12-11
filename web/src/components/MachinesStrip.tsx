import { useState } from 'react'
import type { Meter } from '../health'
import { machineRow } from '../health'
import { useApp } from '../store'
import { Icon } from '../ui'

const LEVEL_TITLE = { green: 'healthy', amber: 'needs attention', red: 'unhealthy' } as const

function meterTone(percent: number): string {
  return percent >= 80 ? 'hot' : percent >= 55 ? 'warm' : ''
}

function MiniMeter({ meter }: { meter: Meter }) {
  const percent = Math.max(0, Math.min(100, Math.round(meter.percent)))
  return (
    <span role="img" aria-label={`${meter.label} ${percent}%`} className="meter">
      <span className={`fill ${meterTone(percent)}`} style={{ width: `${percent}%` }} />
    </span>
  )
}

export function MachinesStrip() {
  const live = useApp((state) => state.live)
  const status = useApp((state) => state.status)
  const offlineSince = useApp((state) => state.offlineSince)
  const daemonName = useApp((state) => state.daemonName)
  const row = machineRow(live, status, offlineSince, daemonName)
  const [showsProblems, setShowsProblems] = useState(false)
  return (
    <section className="machines" aria-label="Machines">
      <div className="machines-head">
        <span>Machines</span>
        <span className="meter-labels" aria-hidden="true"><span>CPU</span><span>RAM</span><span>Disk</span></span>
      </div>
      <button type="button" className="machine-row" aria-expanded={showsProblems} onClick={() => setShowsProblems(!showsProblems)}
        aria-label={`${row.name}, ${row.summary}${row.level ? `, ${LEVEL_TITLE[row.level]}` : ''}`}>
        <span className={`light ${row.level ?? ''}`} aria-hidden="true" />
        <Icon name="laptop" size={13} />
        <span className="name" aria-hidden="true">{row.name}</span>
        {row.meters ? <span className="meters">{row.meters.map((meter) => <MiniMeter key={meter.label} meter={meter} />)}</span>
          : <span className={`numbers ${row.summary === 'Offline' ? 'offline' : ''}`} aria-hidden="true">{row.summary}</span>}
      </button>
      {showsProblems && (
        <ul className="machine-problems" aria-label={`${row.name} problems`}>
          {row.problems.map((problem) => <li key={problem}>{problem}</li>)}
        </ul>
      )}
    </section>
  )
}
