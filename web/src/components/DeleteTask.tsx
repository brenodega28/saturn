import { useState } from 'react'
import type { ChatDependent } from '../protocol'
import { useApp } from '../store'
import { usePendingAction } from '../ui'

export function DeleteTask({ chatID, title }: { chatID: number; title: string }) {
  const run = useApp((state) => state.run)
  const [dependents, setDependents] = useState<ChatDependent[] | null>(null)
  const [runPending, busy] = usePendingAction()
  const ask = () => runPending(async () => {
    const reply = await run((commands) => commands.chatDependents(chatID), 'Couldn’t check for dependent tasks')
    if (reply) setDependents(reply.dependents)
  })
  const confirm = () => runPending(async () => {
    const done = await run((commands) => commands.deleteChat(chatID, (dependents?.length ?? 0) > 0), 'Couldn’t delete the task')
    if (done) setDependents(null)
  })
  if (dependents === null) {
    return <button type="button" className="button danger" disabled={busy} aria-busy={busy} onClick={ask}>Delete task</button>
  }
  return (
    <div className="delete-warning" role="alertdialog" aria-label={`Delete ${title}`}>
      <b>Delete “{title}”?</b>
      {dependents.length > 0 && (
        <>
          <span>These tasks depend on it and will be deleted too:</span>
          <ul>{dependents.map((dependent) => <li key={dependent.id}>{dependent.title}</li>)}</ul>
        </>
      )}
      <span className="delete-warning-actions">
        <button type="button" className="button" disabled={busy} onClick={() => setDependents(null)}>Cancel</button>
        <button type="button" className="button danger" disabled={busy} aria-busy={busy} onClick={confirm}>
          {dependents.length > 0 ? `Delete ${dependents.length + 1} tasks` : 'Delete task'}
        </button>
      </span>
    </div>
  )
}
