import type { ChatSummary } from '../../chats'
import { plural } from '../../format'
import { selectDiff, useApp } from '../../store'
import { DiffCounts } from '../ThreadRow'

export function ChangesSection({ summary }: { summary: ChatSummary }) {
  const run = summary.latestRun
  const diff = useApp((state) => (run ? selectDiff(state, run.id) : undefined))
  const setReviewing = useApp((state) => state.setReviewing)
  const ready = diff?.status === 'ready' ? diff.diff : undefined
  const paths = ready?.paths ?? []
  const counts = new Map((ready?.files ?? []).map((file) => [file.path, file]))
  const open = (file: string | null = null) => setReviewing(true, file)
  return (
    <section className="section" aria-label="Changes">
      <h3>
        Changes
        {ready && ready.added + ready.deleted > 0 && <DiffCounts added={ready.added} deleted={ready.deleted} />}
        {paths.length > 0 && <span className="aside">· {plural(paths.length, 'file')}</span>}
      </h3>
      {diff?.status === 'loading' && <p className="muted-text">Loading changes…</p>}
      {diff?.status === 'error' && <p className="muted-text">Couldn’t load the changes: {diff.message}</p>}
      {(!run || (diff?.status === 'ready' && paths.length === 0)) && <p className="muted-text">No changes yet.</p>}
      {paths.length > 0 && (
        <div className="list-card">
          {paths.slice(0, 8).map((path) => {
            const count = counts.get(path)
            return (
              <button key={path} type="button" className="file-row hover" onClick={() => open(path)}>
                <span title={path}>{path}</span>
                {count && <DiffCounts added={count.added} deleted={count.deleted} />}
              </button>
            )
          })}
          {paths.length > 8 && <button type="button" className="file-row hover more" onClick={() => open()}>{paths.length - 8} more</button>}
        </div>
      )}
    </section>
  )
}
