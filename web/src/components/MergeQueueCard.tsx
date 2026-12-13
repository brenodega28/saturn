import { useState } from 'react'
import type { MergeQueueEntry, MergeQueueState } from '../protocol'
import { canRemoveFromMergeQueue, moveInMergeQueue } from '../protocol'
import type { Chat, Project } from '../records'
import { useApp } from '../store'
import { Icon, usePendingAction } from '../ui'

const CHIPS: Record<MergeQueueState, { label: string; tone: string }> = {
  queued: { label: 'queued', tone: 'idle' },
  merging: { label: 'merging', tone: 'build' },
  conflict: { label: 'conflict', tone: 'stuck' },
  resolving: { label: 'conflict · resolving', tone: 'need' },
  held: { label: 'held', tone: 'review' },
  merged: { label: 'merged', tone: 'done' },
  failed: { label: 'failed', tone: 'stuck' },
  removed: { label: 'removed', tone: 'idle' },
}

export function shownMergeQueue(chat: Pick<Chat, 'id' | 'kind' | 'projectId' | 'closedAt'>, project: Pick<Project, 'kind'>, entries: MergeQueueEntry[]): MergeQueueEntry[] {
  if (chat.kind !== 'chat' || chat.closedAt) return []
  const global = project.kind === 'global'
  return entries
    .filter((entry) => entry.state !== 'merged' && entry.state !== 'removed' && (global ? entry.ownerChatId === chat.id : entry.projectId === chat.projectId))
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
          <MergeQueueRow key={entry.id} entry={entry} entries={entries} />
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

function ReorderButtons({ entry, entries }: { entry: MergeQueueEntry; entries: MergeQueueEntry[] }) {
  const run = useApp((state) => state.run)
  const [runPending, busy] = usePendingAction()
  const move = (offset: -1 | 1) => {
    const taskIds = moveInMergeQueue(entries, entry.taskId, offset)
    if (taskIds) void runPending(() => run((commands) => commands.reorderMergeQueue(entry.projectId, taskIds), 'Couldn’t reorder the merge queue'))
  }
  const up = moveInMergeQueue(entries, entry.taskId, -1)
  const down = moveInMergeQueue(entries, entry.taskId, 1)
  if (!up && !down) return null
  return (
    <span className="merge-queue-move">
      <button type="button" aria-label={`Move ${entry.title} up`} title="Move up" disabled={!up || busy} onClick={() => move(-1)}>
        <Icon name="chevronUp" size={16} />
      </button>
      <button type="button" aria-label={`Move ${entry.title} down`} title="Move down" disabled={!down || busy} onClick={() => move(1)}>
        <Icon name="chevronDown" size={16} />
      </button>
    </span>
  )
}

function MergeQueueRow({ entry, entries }: { entry: MergeQueueEntry; entries: MergeQueueEntry[] }) {
  const [confirming, setConfirming] = useState(false)
  const chip = CHIPS[entry.state]
  const detail = entry.state === 'held' && entry.holdUntilTitle ? `after ${entry.holdUntilTitle}` : entry.state === 'failed' ? entry.error : undefined
  const removable = canRemoveFromMergeQueue(entry.state)
  return (
    <li className="merge-queue-item">
      <div className="merge-queue-row">
        <span className="merge-queue-place mono">{entry.position}</span>
        <span className="merge-queue-title">
          <span>{entry.title}</span>
          {detail && <span className="merge-queue-detail">{detail}</span>}
        </span>
        <span className={`pill bg-${chip.tone} tone-${chip.tone}`}>{chip.label}</span>
        <ReorderButtons entry={entry} entries={entries} />
        {removable && !confirming && (
          <button type="button" className="merge-queue-remove" aria-label={`Remove ${entry.title} from queue`} title="Remove from queue" onClick={() => setConfirming(true)}>
            <Icon name="cross" size={16} />
          </button>
        )}
      </div>
      {removable && confirming && <RemoveConfirmation entry={entry} onKeep={() => setConfirming(false)} />}
    </li>
  )
}

function RemoveConfirmation({ entry, onKeep }: { entry: MergeQueueEntry; onKeep: () => void }) {
  const run = useApp((state) => state.run)
  const [runPending, busy] = usePendingAction()
  const remove = async () => {
    const done = await runPending(() => run((commands) => commands.removeFromMergeQueue(entry.taskId), 'Couldn’t remove the task from the merge queue'))
    if (done === undefined) onKeep()
  }
  return (
    <div className="merge-queue-confirm" role="group" aria-label={`Remove ${entry.title}?`}>
      <span>Remove from queue? Its run is cancelled; the branch is kept.</span>
      <span className="merge-queue-confirm-actions">
        <button type="button" className="button" disabled={busy} onClick={onKeep}>Keep</button>
        <button type="button" className="button danger" disabled={busy} aria-busy={busy} onClick={remove}>Remove from queue</button>
      </span>
    </div>
  )
}
