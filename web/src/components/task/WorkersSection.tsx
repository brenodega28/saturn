import { useEffect, useState } from 'react'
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

export function WorkersSection({ summary }: { summary: ChatSummary }) {
  const state = useApp()
  const live = selectLive(state)
  const records = selectRecords(state)
  const activity = selectActivity(state)[summary.chat.id] ?? []
  const loadActivity = state.loadActivity
  const chatID = summary.chat.id
  useEffect(() => { loadActivity(chatID) }, [chatID, summary.workers.length])
  const anyRunning = summary.workers.some((agent) => workerState(agent, live) === 'working')
  useTick(anyRunning)
  return (
    <section className="section" aria-label="Workers">
      <h3>Workers{summary.workers.length > 0 && <span className="aside">{summary.workers.length}</span>}</h3>
      {summary.workers.length === 0 && <p className="muted-text">{summary.latestRun ? 'No workers on this chat yet.' : 'No workers yet.'}</p>}
      {summary.workers.map((agent) => {
        const worker = workerState(agent, live)
        const lines = activity.filter((line) => line.agentId === agent.id)
        const command = lines.flatMap((line) => line.tools).filter((tool) => !tool.isFinished).map((tool) => `${tool.name} ${tool.target}`.trim()).pop()
        const cost = records.usage.filter((entry) => entry.agentId === agent.id).reduce((sum, entry) => sum + entry.costUSD, 0)
        const since = summary.latestRun?.startedAt ?? summary.chat.createdAt
        return (
          <div key={agent.id} className="person worker">
            <Avatar kind={agentKind(agent)} name={agent.name} size={34} busy={worker === 'working'} />
            <span className="body">
              <span className="name">{agent.name}<span className="model">{modelTitle(agent.model, live.agyModels, live.claudeModelVersions)}</span></span>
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
