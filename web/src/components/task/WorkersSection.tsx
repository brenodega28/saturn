import { useEffect, useMemo, useState } from 'react'
import type { ChatSummary } from '../../chats'
import { elapsed, formatCost, modelTitle } from '../../format'
import { agentKind } from '../../records'
import { selectActivity, selectLive, selectRecords, useApp } from '../../store'
import { WORKER_LABEL, WORKER_TONE, firstLine, workerState } from '../../thread'
import { Avatar } from '../../ui'

function useTick(active: boolean) {
  const [, setTick] = useState(0)
  useEffect(() => {
    if (!active) return
    const timer = setInterval(() => setTick((tick) => tick + 1), 1000)
    return () => clearInterval(timer)
  }, [active])
}

const EMPTY_ACTIVITY: never[] = []

export function WorkersSection({ summary }: { summary: ChatSummary }) {
  const chatID = summary.chat.id
  const liveAgents = useApp((state) => selectLive(state).agents)
  const agyModels = useApp((state) => selectLive(state).agyModels)
  const claudeModelVersions = useApp((state) => selectLive(state).claudeModelVersions)
  const usage = useApp((state) => selectRecords(state).usage)
  const activity = useApp((state) => selectActivity(state)[chatID] ?? EMPTY_ACTIVITY)
  const loadActivity = useApp((state) => state.loadActivity)
  useEffect(() => { loadActivity(chatID) }, [chatID, summary.workers.length, loadActivity])
  const anyRunning = summary.workers.some((agent) => workerState(agent, { agents: liveAgents }) === 'working')
  useTick(anyRunning)

  const costByAgent = useMemo(() => {
    const map = new Map<number, number>()
    for (const entry of usage) {
      if (entry.agentId !== null) map.set(entry.agentId, (map.get(entry.agentId) ?? 0) + entry.costUSD)
    }
    return map
  }, [usage])

  return (
    <section className="section" aria-label="Workers">
      <h3>Workers{summary.workers.length > 0 && <span className="aside">{summary.workers.length}</span>}</h3>
      {summary.workers.length === 0 && <p className="muted-text">{summary.latestRun ? 'No workers on this chat yet.' : 'No workers yet.'}</p>}
      {summary.workers.map((agent) => {
        const worker = workerState(agent, { agents: liveAgents })
        const lines = activity.filter((line) => line.agentId === agent.id)
        const command = lines.flatMap((line) => line.tools).filter((tool) => !tool.isFinished).map((tool) => `${tool.name} ${tool.target}`.trim()).pop()
        const cost = costByAgent.get(agent.id) ?? 0
        const since = summary.latestRun?.startedAt ?? summary.chat.createdAt
        return (
          <div key={agent.id} className="person worker">
            <Avatar kind={agentKind(agent)} name={agent.name} size={34} busy={worker === 'working'} />
            <span className="body">
              <span className="name">{agent.name}<span className="model">{modelTitle(agent.model, agyModels, claudeModelVersions)}</span></span>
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
