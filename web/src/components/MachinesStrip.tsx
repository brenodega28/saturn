import type { Meter } from '../health'
import { machineRow } from '../health'
import type { MachineView } from '../store'
import { selectMachines, useApp } from '../store'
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
  const machines = useApp(selectMachines)
  const openMachine = useApp((state) => state.openMachine)
  const fleetError = useApp((state) => state.fleetError)
  return (
    <section className="machines" aria-label="Machines">
      <div className="machines-head">
        <span>Machines</span>
        <span className="meter-labels" aria-hidden="true"><span>CPU</span><span>RAM</span><span>Disk</span></span>
      </div>
      {machines.map((view) => view.primary
        ? <button key="primary" type="button" className="machine-row" onClick={openMachine} aria-label={rowLabel(view)}><MachineRowBody view={view} /></button>
        : <div key={view.daemonID} className="machine-row" role="group" aria-label={rowLabel(view)} title={view.statusDetail}><MachineRowBody view={view} /></div>)}
      {fleetError && <p className="machine-offline" role="alert">{fleetError}</p>}
    </section>
  )
}

function rowLabel(view: MachineView): string {
  const row = viewRow(view)
  const detail = view.statusDetail && row.summary === 'Offline' ? `, ${view.statusDetail}` : ''
  return `${row.name}, ${row.summary}${row.level ? `, ${LEVEL_TITLE[row.level]}` : ''}${detail}`
}

function viewRow(view: MachineView) {
  return machineRow(view.live, view.status, view.offlineSince, view.name)
}

function MachineRowBody({ view }: { view: MachineView }) {
  const row = viewRow(view)
  return (
    <>
      <span className={`light ${row.level ?? ''}`} aria-hidden="true" />
      <Icon name={view.primary ? 'laptop' : 'server'} size={13} />
      <span className="name" aria-hidden="true">{row.name}</span>
      {row.meters ? <span className="meters">{row.meters.map((meter) => <MiniMeter key={meter.label} meter={meter} />)}</span>
        : <span className={`numbers ${row.summary === 'Offline' ? 'offline' : ''}`} aria-hidden="true">{row.summary}</span>}
    </>
  )
}
