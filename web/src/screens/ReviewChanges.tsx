import { useEffect, useMemo, useRef, useState } from 'react'
import { plural } from '../format'
import { recordIndexes } from '../records'
import { selectCurrent, selectCurrentReview, selectDiff, selectRecords, useApp } from '../store'
import { chatChecks, checksLabel } from '../thread'
import { IconButton, usePendingAction } from '../ui'
import { DiffCounts } from '../components/ThreadRow'

const EMPTY_STEPS: never[] = []
const FILES_WINDOW_SIZE = 100
const FILES_WINDOW_STEP = 100

export function ReviewChanges() {
  const summary = useApp(selectCurrent)
  const run = summary?.latestRun ?? null
  const review = useApp((state) => selectCurrentReview(state, summary))
  const steps = useApp((state) => (run ? recordIndexes(selectRecords(state)).stepsByRun.get(run.id) ?? EMPTY_STEPS : EMPTY_STEPS))
  const diff = useApp((state) => (run ? selectDiff(state, run.id) : undefined))
  const reviewFile = useApp((state) => state.reviewFile)
  const loadDiff = useApp((state) => state.loadDiff)
  const setReviewing = useApp((state) => state.setReviewing)
  const runAction = useApp((state) => state.run)

  const [feedback, setFeedback] = useState('')
  const [asking, setAsking] = useState(false)
  const [visibleFiles, setVisibleFiles] = useState(FILES_WINDOW_SIZE)
  const [runPending, busy] = usePendingAction()
  const focused = useRef<HTMLLIElement>(null)
  useEffect(() => {
    setVisibleFiles(FILES_WINDOW_SIZE)
    if (run) loadDiff(run.id, true)
  }, [run?.id, loadDiff])
  const diffReady = diff?.status === 'ready'
  const selectedIndex = diff?.status === 'ready' && reviewFile ? diff.diff.paths.indexOf(reviewFile) : -1
  const fileLimit = selectedIndex >= visibleFiles ? selectedIndex + 1 : visibleFiles
  useEffect(() => {
    focused.current?.scrollIntoView?.({ block: 'center' })
  }, [reviewFile, diffReady])

  const filesByPath = useMemo(() => {
    if (diff?.status !== 'ready' || !diff.diff.files) return null
    const map = new Map<string, { path: string; added: number; deleted: number }>()
    for (const file of diff.diff.files) map.set(file.path, file)
    return map
  }, [diff])

  if (!summary || !run) return null
  const checks = chatChecks(run, steps, summary.hold, summary.workers.length > 0)
  const merged = run.mergedAt !== null
  const close = () => setReviewing(false)

  const approve = async () => {
    const done = await runPending(() => review?.needsApproval
      ? runAction(async (commands) => { await commands.resolveApproval(run.id, true, undefined, review.requestID ?? undefined); return true }, 'Couldn’t approve the changes')
      : runAction(async (commands) => { await commands.merge(run.id, 'mergeCommit'); return true }, 'Couldn’t merge the changes'), Boolean)
    if (done) close()
  }

  const requestChanges = async () => {
    const note = feedback.trim()
    if (!note) return
    const done = await runPending(() => review?.needsApproval
      ? runAction(async (commands) => { await commands.resolveApproval(run.id, false, note, review.requestID ?? undefined); return true }, 'Couldn’t send your feedback')
      : runAction(async (commands) => { await commands.sendChat(summary.chat.id, note); return true }, 'Couldn’t send your feedback'), Boolean)
    if (done) {
      setFeedback('')
      close()
    }
  }

  return (
    <section className="sheet" role="dialog" aria-modal="true" aria-label="Review changes">
      <header className="chat-header">
        <IconButton label="Back to the chat" icon="back" onClick={close} />
        <div className="chat-heading">
          <span className="chat-title-line"><h1 className="chat-title">Review changes</h1></span>
          <span className="chat-subtitle">{run.title || summary.chat.title}</span>
        </div>
        <span style={{ width: 44 }} />
      </header>
      <div className="sheet-body">
        <div className="pane">
          {review?.summary && <p className="summary-text">{review.summary}</p>}
          <section className="section" aria-label="Changed files">
            <h3>
              Changed files
              {diff?.status === 'ready' && <DiffCounts added={diff.diff.added} deleted={diff.diff.deleted} />}
              {diff?.status === 'ready' && <span className="aside">· {plural(diff.diff.paths.length, 'file')}</span>}
            </h3>
            {(!diff || diff.status === 'loading') && <p className="muted-text">Loading changes…</p>}
            {diff?.status === 'error' && (
              <p className="muted-text">Couldn’t load the changes: {diff.message} <button type="button" className="button small" onClick={() => loadDiff(run.id, true)}>Retry</button></p>
            )}
            {diff?.status === 'ready' && diff.diff.paths.length === 0 && <p className="muted-text">No changed files.</p>}
            {diff?.status === 'ready' && diff.diff.paths.length > 0 && (
              <ul className="list-card" style={{ listStyle: 'none', margin: 0, padding: 0 }}>
                {diff.diff.paths.slice(0, fileLimit).map((path) => {
                  const count = filesByPath?.get(path)
                  const selected = path === reviewFile
                  return (
                    <li key={path} ref={selected ? focused : undefined} className={selected ? 'file-row selected' : 'file-row'} aria-current={selected || undefined}>
                      <span title={path}>{path}</span>
                      {count && <DiffCounts added={count.added} deleted={count.deleted} />}
                    </li>
                  )
                })}
                {diff.diff.paths.length > fileLimit && (
                  <li className="file-row">
                    <button type="button" className="button grow" onClick={() => setVisibleFiles((count) => Math.max(count, fileLimit) + FILES_WINDOW_STEP)}>
                      Show more files ({diff.diff.paths.length - fileLimit} remaining)
                    </button>
                  </li>
                )}
              </ul>
            )}
            <p className="muted-text">Line-by-line review and pins stay on the Mac.</p>
          </section>
          <section className="section" aria-label="Checks summary">
            <h3>Checks<span className="end">{checksLabel(checks)}</span></h3>
          </section>
        </div>
      </div>
      <div className="sheet-footer">
        {merged ? (
          <p className="muted-text">These changes are merged.</p>
        ) : asking ? (
          <form className="answer-field" onSubmit={(event) => { event.preventDefault(); void requestChanges() }}>
            <label className="sr-only" htmlFor="review-feedback">What should change?</label>
            <textarea id="review-feedback" rows={2} placeholder="What should change?" value={feedback} onChange={(event) => setFeedback(event.target.value)} autoFocus />
            <button type="submit" className="button primary" disabled={busy || !feedback.trim()} aria-busy={busy}>Send</button>
          </form>
        ) : null}
        {!merged && (
          <div className="row">
            <button type="button" className="button grow" aria-pressed={asking} disabled={busy} onClick={() => setAsking(!asking)}>Request changes</button>
            <button type="button" className="button primary grow" disabled={busy} aria-busy={busy} onClick={approve}>{review?.needsApproval ? 'Approve' : 'Approve & merge'}</button>
          </div>
        )}
      </div>
    </section>
  )
}
