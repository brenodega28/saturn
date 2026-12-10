import type { MergeQueueEntry, MergeQueueState } from '../protocol'
import type { Chat, Project } from '../records'

const CHIPS: Record<MergeQueueState, { label: string; tone: string }> = {
  queued: { label: 'queued', tone: 'idle' },
  merging: { label: 'merging', tone: 'build' },
  conflict: { label: 'conflict', tone: 'stuck' },
  resolving: { label: 'conflict · resolving', tone: 'need' },
  held: { label: 'held', tone: 'review' },
  merged: { label: 'merged', tone: 'done' },
  failed: { label: 'failed', tone: 'stuck' },
}

export function shownMergeQueue(chat: Pick<Chat, 'id' | 'kind' | 'projectId' | 'closedAt'>, project: Pick<Project, 'kind'>, entries: MergeQueueEntry[]): MergeQueueEntry[] {
  if (chat.kind !== 'chat' || chat.closedAt) return []
  const global = project.kind === 'global'
  return entries
    .filter((entry) => entry.state !== 'merged' && (global ? entry.ownerChatId === chat.id : entry.projectId === chat.projectId))
    .sort((left, right) => left.projectId - right.projectId || left.position - right.position)
}

export function MergeQueueCard({ entries }: { entries: MergeQueueEntry[] }) {
  if (entries.length === 0) return null
  const conflict = entries.find((entry) => entry.state === 'conflict' || entry.state === 'resolving')
  return (
    <section className="card merge-queue-card" aria-label="Merge queue">
      <span className="card-title"><span>Merge queue</span><span className="pill bg-idle tone-text2">{entries.length}</span></span>
      <ol className="merge-queue-rows">
        {entries.map((entry) => (
          <MergeQueueRow key={entry.id} entry={entry} />
        ))}
      </ol>
      {conflict && conflict.conflictFiles.length > 0 && (
        <p className="merge-queue-files" aria-label="Conflict files">
          <span className="tone-stuck">Conflict</span> in <span className="mono">{conflict.conflictFiles.join(', ')}</span>
        </p>
      )}
    </section>
  )
}

function MergeQueueRow({ entry }: { entry: MergeQueueEntry }) {
  const chip = CHIPS[entry.state]
  const detail = entry.state === 'held' && entry.holdUntilTitle ? `after ${entry.holdUntilTitle}` : entry.state === 'failed' ? entry.error : undefined
  return (
    <li className="merge-queue-row">
      <span className="merge-queue-place mono">{entry.position}</span>
      <span className="merge-queue-title">
        <span>{entry.title}</span>
        {detail && <span className="merge-queue-detail">{detail}</span>}
      </span>
      <span className={`pill bg-${chip.tone} tone-${chip.tone}`}>{chip.label}</span>
    </li>
  )
}
