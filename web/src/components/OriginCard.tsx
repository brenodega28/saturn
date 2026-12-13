import { useCallback, useEffect, useState } from 'react'
import { plural, shortTime } from '../format'
import type { OriginStatus } from '../protocol'
import { selectFocus, useApp } from '../store'
import { usePendingAction } from '../ui'

type Origin = { status: 'loading' } | { status: 'ready'; origin: OriginStatus } | { status: 'error'; message: string }

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

export function OriginCard({ projectId }: { projectId: number }) {
  const [origin, setOrigin] = useState<Origin>({ status: 'loading' })
  const [confirming, setConfirming] = useState(false)
  const [pushError, setPushError] = useState<string | null>(null)
  const [runPending, busy] = usePendingAction()
  const daemonID = useApp((state) => selectFocus(state)?.daemonID)

  const refresh = useCallback(async () => {
    const session = selectFocus(useApp.getState())
    if (!session) return
    try {
      setOrigin({ status: 'ready', origin: await session.commands.originStatus(projectId) })
    } catch (error) {
      setOrigin({ status: 'error', message: messageOf(error) })
    }
  }, [daemonID, projectId])

  useEffect(() => {
    setOrigin({ status: 'loading' })
    setConfirming(false)
    setPushError(null)
    void refresh()
  }, [refresh])

  const push = async () => {
    const session = selectFocus(useApp.getState())
    if (!session) return
    setPushError(null)
    const result = await runPending(async () => {
      try {
        return await session.commands.pushProject(projectId)
      } catch (error) {
        return { ok: false, output: messageOf(error) }
      }
    })
    if (!result) return
    if (result.ok) {
      setConfirming(false)
      await refresh()
    } else {
      setPushError(result.output || 'The push failed.')
    }
  }

  const status = origin.status === 'ready' ? origin.origin : null
  const canPush = !!status?.upstream && status.ahead > 0
  return (
    <section className="section" aria-label="Main vs origin">
      <h3>Main vs origin{status && <span className="end mono">{status.branch}</span>}</h3>
      <div className="list-card origin-card">
        {origin.status === 'loading' && <p className="muted-text origin-note">Checking origin…</p>}
        {origin.status === 'error' && <p className="muted-text origin-note" role="alert">Couldn’t check origin: {origin.message}</p>}
        {status && (
          <>
            <div className="origin-counts">
              <span className="main">{plural(status.ahead, 'commit')} not pushed / {status.behind} behind</span>
              <span className="sub mono">{status.upstream ?? 'No upstream branch'}</span>
            </div>
            {status.error && <p className="origin-error" role="alert">{status.error}</p>}
            {status.recent.length > 0 && (
              <ul className="commit-list" aria-label="Recent commits">
                {status.recent.slice(0, 5).map((commit) => (
                  <li key={commit.sha}>
                    <span className="mono sha">{commit.sha.slice(0, 7)}</span>
                    <span className="subject">{commit.subject}</span>
                    <time className="when" dateTime={commit.date}>{shortTime(new Date(commit.date))}</time>
                  </li>
                ))}
              </ul>
            )}
            {pushError && <p className="origin-error" role="alert">{pushError}</p>}
            {!confirming && (
              <div className="origin-actions">
                <button type="button" className="button" disabled={!canPush} onClick={() => setConfirming(true)}>Push</button>
              </div>
            )}
            {confirming && (
              <div className="merge-queue-confirm" role="group" aria-label="Confirm push">
                <span>Push {plural(status.ahead, 'commit')} to {status.upstream}?</span>
                <span className="merge-queue-confirm-actions">
                  <button type="button" className="button" disabled={busy} onClick={() => setConfirming(false)}>Cancel</button>
                  <button type="button" className="button primary" disabled={busy} aria-busy={busy} onClick={push}>Push to origin</button>
                </span>
              </div>
            )}
          </>
        )}
      </div>
    </section>
  )
}
