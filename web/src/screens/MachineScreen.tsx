import { useEffect } from 'react'
import { machineRow } from '../health'
import type { ResourceCard } from '../machine'
import { agentKind, chatsText, checkProgress, formatBytes, formatUptime, lastRunText, resourceCards, runningFor, workersText } from '../machine'
import type { DiagnosticCheck, DiagnosticsReport, MachineAgent, MachineApp, MachineDetail, MachineProject, MachineTool } from '../protocol'
import { useApp } from '../store'
import { Avatar, Icon, IconButton, ProjectTile, usePendingAction } from '../ui'

function Sparkline({ values, tone: level }: { values: number[]; tone: string }) {
  return (
    <span className="sparkline" aria-hidden="true">
      {values.map((value, index) => <span key={index} className={`bar ${level}`} style={{ height: `${Math.max(6, value)}%` }} />)}
    </span>
  )
}

function ResourceTile({ card }: { card: ResourceCard }) {
  return (
    <li className="resource-card" aria-label={`${card.label} ${card.value}`}>
      <span className="resource-label">{card.label}</span>
      <span className={`resource-value ${card.tone}`}>{card.value}</span>
      <Sparkline values={card.bars} tone={card.tone} />
      <span className="resource-sub">{card.subline}</span>
    </li>
  )
}

function Header({ detail, offline, onBack, onRun, running, diagnostics }: {
  detail: MachineDetail; offline: boolean; onBack: () => void; onRun: () => void; running: boolean; diagnostics?: DiagnosticsReport
}) {
  const level = offline ? 'offline' : detail.status.level
  const facts = [
    detail.connection.text, detail.model, detail.os, `Up ${formatUptime(detail.uptimeSeconds)}`,
    detail.connection.kind === 'ssh' ? (detail.latencyMs === undefined ? '' : `${Math.round(detail.latencyMs)} ms`) : `Saturn ${detail.saturnVersion}`,
  ].filter(Boolean)
  return (
    <>
      <header className="chat-header">
        <IconButton label="Back" icon="back" onClick={onBack} />
        <div className="chat-heading"><span className="chat-title-line"><h1 className="chat-title">Machine</h1></span></div>
        <span style={{ width: 44 }} />
      </header>
      <section className="machine-header" aria-label="Machine">
        <span className="machine-icon"><Icon name={detail.kind === 'server' ? 'server' : 'laptop'} size={26} /></span>
        <div className="machine-title">
          <h2>{detail.name}</h2>
          <span className={`status-pill ${level}`}><span className="pill-dot" />{offline ? 'Offline' : detail.status.text}</span>
        </div>
        <p className="machine-facts">{facts.join(' · ')}</p>
        {detail.daemonVersion && (
          <p className="machine-daemon">
            <span>Orbit</span><b>{detail.daemonVersion}</b>
            {detail.daemonUpdateAvailable === true && <span className="update-tag">Update available</span>}
          </p>
        )}
        <button type="button" className="button primary" disabled={offline || running} onClick={onRun}>
          {running ? <><span className="spinner" aria-hidden="true" />Running diagnostics…</> : diagnostics ? 'Run again' : 'Run diagnostics'}
        </button>
      </section>
    </>
  )
}

function ProjectsSection({ projects, onOpen, onAdd }: { projects: MachineProject[]; onOpen: (project: MachineProject) => void; onAdd: () => void }) {
  return (
    <section className="section" aria-label="Projects on this machine">
      <h3>Projects on this machine<span className="aside">{projects.length}</span></h3>
      <ul className="machine-list">
        {projects.map((project) => (
          <li key={project.id}>
            <button type="button" className="machine-project" onClick={() => onOpen(project)} aria-label={`${project.name}, ${project.branch}, ${chatsText(project)}, ${workersText(project)}`}>
              <ProjectTile name={project.name} size={28} />
              <span className="grow"><b>{project.name}</b><small>{project.path}</small><small>{project.branch} · {chatsText(project)} · {workersText(project)} · {formatBytes(project.diskBytes)}</small></span>
              <Icon name="chevronRight" size={16} />
            </button>
          </li>
        ))}
      </ul>
      <button type="button" className="button small" onClick={onAdd}><Icon name="plus" size={16} />Add a project here</button>
    </section>
  )
}

function AgentRow({ agent }: { agent: MachineAgent }) {
  return (
    <li className="machine-agent">
      <Avatar kind={agentKind(agent)} name={agent.name} size={28} busy />
      <span className="grow"><b>{agent.name} · {agent.project}</b><small>{agent.activity}</small></span>
      <span className="agent-stats">{Math.round(agent.cpuPercent)}% · {formatBytes(agent.memoryBytes)}<small>{runningFor(agent.startedAt)}</small></span>
    </li>
  )
}

function CheckRow({ check, topApps, onFix }: { check: DiagnosticCheck; topApps?: MachineApp[]; onFix: (check: DiagnosticCheck) => void }) {
  const glyph = check.state === 'ok' ? 'check' : check.state === 'warn' || check.state === 'fail' ? 'alert' : null
  return (
    <li className={`check ${check.state}`}>
      <span className="check-state" aria-label={check.state}>{check.state === 'running' ? <span className="spinner" aria-hidden="true" /> : glyph ? <Icon name={glyph} size={16} /> : <span className="waiting-dot" />}</span>
      <span className="grow">
        <b>{check.name}</b>
        {check.result && <small>{check.result}</small>}
        {check.note && <small className="note">{check.note}</small>}
        {check.fix && <button type="button" className="button small" onClick={() => onFix(check)}>{check.fix.title}</button>}
        {check.fix?.id === 'showTopApps' && topApps && (
          <ul className="top-apps" aria-label="Top apps by memory">{topApps.map((app) => <li key={app.name}><span>{app.name}</span><span>{formatBytes(app.bytes)}</span></li>)}</ul>
        )}
      </span>
    </li>
  )
}

function DiagnosticsSection({ report, topApps, copied, onFix, onCopy }: {
  report?: DiagnosticsReport; topApps?: MachineApp[]; copied?: boolean; onFix: (check: DiagnosticCheck) => void; onCopy: () => void
}) {
  const progress = report ? checkProgress(report) : null
  const running = report?.state === 'running'
  return (
    <section className="section" aria-label="Diagnostics">
      <h3>Diagnostics</h3>
      {!report && <p className="machine-empty">No diagnostics yet. Run them to check this machine.</p>}
      {report && running && progress && (
        <div className="progress" role="status">
          <span>{progress.current ? `Checking ${progress.current.name.toLowerCase()}…` : 'Checking…'} {Math.min(progress.total, progress.finished + 1)} of {progress.total}</span>
          <span className="bar-track"><span style={{ width: `${(progress.finished / Math.max(1, progress.total)) * 100}%` }} /></span>
        </div>
      )}
      {report && !running && <p className="machine-sub">{lastRunText(report)}</p>}
      {report && <ul className="machine-list">{report.checks.map((check) => <CheckRow key={check.id} check={check} topApps={topApps} onFix={onFix} />)}</ul>}
      {report && !running && (
        <div className="diagnostics-footer">
          <span>{report.durationMs === undefined ? '' : `Took ${(report.durationMs / 1000).toFixed(1)} s`}</span>
          <button type="button" className="button small" onClick={onCopy}>{copied ? 'Copied' : 'Copy report'}</button>
        </div>
      )}
    </section>
  )
}

function ToolRow({ tool }: { tool: MachineTool }) {
  const text = tool.state === 'ok' ? tool.version ?? 'installed' : tool.state === 'missing' ? 'missing' : 'not running'
  return <li className="machine-tool"><span>{tool.name}</span><span className={tool.state === 'ok' ? '' : 'amber'}>{text}</span></li>
}

const REFRESH_MS = 15_000

export function MachineScreen() {
  const machine = useApp((state) => state.machine)
  const status = useApp((state) => state.status)
  const live = useApp((state) => state.live)
  const offlineSince = useApp((state) => state.offlineSince)
  const daemonName = useApp((state) => state.daemonName)
  const daemonID = useApp((state) => state.daemonID)
  const loadMachine = useApp((state) => state.loadMachine)
  const closeMachine = useApp((state) => state.closeMachine)
  const openCommanderChat = useApp((state) => state.openCommanderChat)
  const openGeneralChat = useApp((state) => state.openGeneralChat)
  const applyFix = useApp((state) => state.applyFix)
  const runDiagnostics = useApp((state) => state.runDiagnostics)
  const copyReport = useApp((state) => state.copyReport)
  const [runOnce, running] = usePendingAction()
  const offline = status !== 'online'
  useEffect(() => {
    if (status !== 'online') return
    void loadMachine()
    const timer = setInterval(() => void useApp.getState().loadMachine(), REFRESH_MS)
    return () => clearInterval(timer)
  }, [status, loadMachine])

  const close = () => closeMachine()
  const detail = machine?.status === 'ready' ? machine.detail : null
  const report = detail?.diagnostics
  const diagnosing = report?.state === 'running' || running
  const fallback = machineRow(live, status, offlineSince, daemonName)

  const openProject = (project: MachineProject) => {
    close()
    void openCommanderChat(project.id, daemonID)
  }
  const addProject = () => {
    close()
    void openGeneralChat()
  }
  const fix = (check: DiagnosticCheck) => {
    if (check.fix) void applyFix(check.fix.id)
  }

  return (
    <section className="sheet machine-screen" role="dialog" aria-modal="true" aria-label="Machine">
      {detail ? (
        <Header detail={detail} offline={offline} onBack={close} running={diagnosing} diagnostics={report} onRun={() => void runOnce(() => runDiagnostics())} />
      ) : (
        <header className="chat-header">
          <IconButton label="Back" icon="back" onClick={close} />
          <div className="chat-heading"><span className="chat-title-line"><h1 className="chat-title">{fallback.name}</h1></span></div>
          <span style={{ width: 44 }} />
        </header>
      )}
      <div className="sheet-body">
        {!detail && machine?.status === 'error' && <p className="machine-empty" role="alert">Couldn’t load this machine: {machine.message}</p>}
        {!detail && machine?.status !== 'error' && <p className="machine-empty" role="status">{offline ? 'Offline. No saved facts for this machine yet.' : 'Loading machine…'}</p>}
        {detail && (
          <div className="pane">
            <section className="section" aria-label="Resources">
              <h3>Resources</h3>
              <ul className="resource-grid">{resourceCards(detail).map((card) => <ResourceTile key={card.key} card={card} />)}</ul>
            </section>
            <ProjectsSection projects={detail.projects} onOpen={openProject} onAdd={addProject} />
            <section className="section" aria-label="Running now">
              <h3>Running now</h3>
              {detail.agents.length === 0 ? <p className="machine-empty">Nothing running on this machine right now.</p>
                : <ul className="machine-list">{detail.agents.map((agent) => <AgentRow key={agent.id} agent={agent} />)}</ul>}
            </section>
            <DiagnosticsSection report={report} topApps={machine?.status === 'ready' ? machine.topApps : undefined} copied={machine?.status === 'ready' ? machine.copied : false}
              onFix={fix} onCopy={() => void copyReport()} />
            <section className="section" aria-label="Installed tools">
              <h3>Installed tools</h3>
              <ul className="machine-list">{detail.tools.map((tool) => <ToolRow key={tool.name} tool={tool} />)}</ul>
            </section>
          </div>
        )}
      </div>
    </section>
  )
}
