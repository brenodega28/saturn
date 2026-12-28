import type { ChatSummary } from './chats'
import { stageLabel } from './chats'
import type { LiveState } from './protocol'
import type { Records } from './records'
import { runPipeline } from './records'
import { weekStart } from './screens/SpendLimitsPanel'

export type TaskGroupId = 'needsYou' | 'running' | 'ready' | 'waiting' | 'finished'

export const TASK_GROUP_TITLES: Record<TaskGroupId, string> = { needsYou: 'Needs you', running: 'Running', ready: 'Ready to merge', waiting: 'Waiting', finished: 'Finished' }

const GROUP_OF_STAGE: Partial<Record<ChatSummary['stage'], TaskGroupId>> = {
  needsYou: 'needsYou', stuck: 'needsYou', building: 'running', inReview: 'running', queuedToMerge: 'running', readyToMerge: 'ready', waiting: 'waiting', finished: 'finished',
}

export function taskGroups(open: ChatSummary[], projectID: number | null): Array<{ id: TaskGroupId; tasks: ChatSummary[] }> {
  const tasks = open.filter((summary) => summary.chat.kind === 'task' && summary.project.kind !== 'global' && (projectID === null || summary.project.id === projectID))
  const ids: TaskGroupId[] = ['needsYou', 'running', 'ready', 'waiting', 'finished']
  return ids
    .map((id) => ({ id, tasks: tasks.filter((summary) => GROUP_OF_STAGE[summary.stage] === id).sort((a, b) => b.lastActivity.getTime() - a.lastActivity.getTime()) }))
    .filter((group) => group.tasks.length > 0)
}

export function stepText(summary: ChatSummary, live: LiveState): string {
  const run = summary.latestRun
  const step = run?.currentStep ? runPipeline(run).steps.find((candidate) => candidate.id === run.currentStep) : undefined
  const worker = summary.workers.find((agent) => live.agents.get(agent.id)?.isRunning)
  return [worker?.name, step?.title].filter(Boolean).join(' · ') || stageLabel(summary.stage, summary.waitingOn)
}

function startOfToday(now: Date): Date {
  const start = new Date(now)
  start.setHours(0, 0, 0, 0)
  return start
}

export interface ProjectSpend { today: number; week: number }

export function projectSpend(records: Records, projectID: number | null, now = new Date()): ProjectSpend {
  const runs = new Map(records.runs.map((run) => [run.id, run]))
  const agents = new Map(records.agents.map((agent) => [agent.id, agent]))
  const today = startOfToday(now)
  const week = weekStart(now)
  const total: ProjectSpend = { today: 0, week: 0 }
  for (const entry of records.usage) {
    if (!entry.recordedAt) continue
    const owner = (entry.runId !== null ? runs.get(entry.runId)?.projectId : undefined) ?? (entry.agentId !== null ? agents.get(entry.agentId)?.projectId : undefined)
    if (projectID !== null && owner !== projectID) continue
    if (entry.recordedAt >= week) total.week += entry.costUSD
    if (entry.recordedAt >= today) total.today += entry.costUSD
  }
  return total
}
