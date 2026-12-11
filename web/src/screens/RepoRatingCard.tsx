import { useEffect, useId, useMemo, useState } from 'react'
import { createPortal } from 'react-dom'
import { clockTime, duration } from '../format'
import { Markdown } from '../markdown'
import type { RepoRatingDetail, RepoRatingPayload } from '../protocol'
import type { CategoryGain } from '../rating'
import { bandFor, categoryGains, categoryName, deltaLabel, parseRating, pickedPotential, ratingDelta, shortCommit } from '../rating'
import type { ChatMessage } from '../records'
import { selectRecords, useApp } from '../store'
import { Icon, IconButton, ProjectTile, usePendingAction } from '../ui'

const ARC = 'M39.09 140.91 A72 72 0 1 1 140.91 140.91'

export function RepoRatingMessage({ message }: { message: ChatMessage }) {
  const rating = useMemo(() => parseRating(message.text), [message.text])
  if (!rating) return <p className="note-line">This repo rating couldn’t be read.</p>
  return <RepoRatingCard rating={rating} chatID={message.taskId} projectID={message.projectId} />
}

export function RepoRatingCard({ rating, chatID, projectID }: { rating: RepoRatingPayload; chatID: number; projectID: number }) {
  const run = useApp((state) => state.run)
  const project = useApp((state) => selectRecords(state).projects.find((item) => item.id === projectID))
  const [picked, setPicked] = useState(() => new Set(rating.fixes.map((fix) => fix.id)))
  const [launched, setLaunched] = useState<Record<string, number>>({})
  const [starting, setStarting] = useState<ReadonlySet<string>>(new Set())
  const [runPending, rerating] = usePendingAction()
  const [reportOpen, setReportOpen] = useState(false)

  const started = { ...launched, ...rating.started }
  const gains = categoryGains(rating.categories, rating.fixes, picked)
  const potential = pickedPotential(rating, picked)
  const band = bandFor(rating.score)
  const delta = ratingDelta(rating)
  const createdAt = new Date(rating.createdAt)
  const allPicked = picked.size === rating.fixes.length
  const toLaunch = rating.fixes.filter((fix) => picked.has(fix.id) && started[fix.id] === undefined && !starting.has(fix.id)).map((fix) => fix.id)

  const toggle = (id: string) => setPicked((current) => {
    const next = new Set(current)
    if (next.has(id)) next.delete(id)
    else next.add(id)
    return next
  })
  const toggleAll = () => setPicked(allPicked ? new Set() : new Set(rating.fixes.map((fix) => fix.id)))

  const startFixes = async (fixIDs: string[]) => {
    if (fixIDs.length === 0) return
    setStarting((current) => new Set([...current, ...fixIDs]))
    const chatIDs = await run((commands) => commands.startFixChats(rating.ratingId, fixIDs), fixIDs.length === 1 ? 'Couldn’t start the fix chat' : 'Couldn’t start the fix chats')
    if (chatIDs) {
      setLaunched((current) => {
        const next = { ...current }
        fixIDs.forEach((fixID, index) => { if (chatIDs[index] !== undefined) next[fixID] = chatIDs[index] })
        return next
      })
    }
    setStarting((current) => new Set([...current].filter((id) => !fixIDs.includes(id))))
  }

  const rerate = async () => {
    await runPending(() => run((commands) => commands.rerateRepo(chatID), 'Couldn’t re-rate the repo'))
  }

  return (
    <article className="rating-card" aria-label={`Repo rating for ${project?.name ?? 'this repo'}`}>
      <header className="rating-head">
        <span className="rating-tag mono">/rate-repo</span>
        <span className="rating-heading">Agent readiness</span>
        <span className="rating-where">
          {project && <ProjectTile name={project.name} />}
          {project && <span>{project.name} ·</span>}
          <span className="mono">{rating.branch} @ {shortCommit(rating.commit)}</span>
        </span>
        <span className="rating-when">
          {!Number.isNaN(createdAt.getTime()) && <>Rated {clockTime(createdAt)} · </>}took {duration(rating.durationSeconds).replace(/(\d)s$/, '$1 s')}
        </span>
      </header>

      <div className="rating-top">
        <div className="rating-score">
          <Gauge score={rating.score} gain={potential - rating.score} bandName={rating.band || band.name} tone={band.tone} />
          {delta && (
            <span className={`rating-delta tone-${delta.points < 0 ? 'stuck' : delta.points > 0 ? 'done' : 'text2'}`}>
              {delta.points !== 0 && <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" className="icon"><path d={delta.points > 0 ? 'M7 17L17 7M9 7h8v8' : 'M7 7l10 10M17 9v8H9'} /></svg>}
              {deltaLabel(delta)}
            </span>
          )}
          <span className="rating-summary">
            {rating.summary}
            {rating.fixes.length > 0 && <> Fix the items below to reach <b>{potential}</b>.</>}
          </span>
        </div>
        <CategoryBars categories={gains} />
      </div>

      {rating.fixes.length > 0 && (
        <section className="rating-fixes" aria-label="How to raise the score">
          <div className="rating-fixes-head">
            <span className="rating-fixes-title">How to raise it</span>
            <span className="rating-fixes-count">{rating.fixes.length} fix{rating.fixes.length === 1 ? '' : 'es'} · ordered by points</span>
            <button type="button" className="rating-link" onClick={toggleAll}>{allPicked ? 'Clear all' : 'Pick all'}</button>
          </div>
          <ul className="rating-fix-list">
            {rating.fixes.map((fix) => (
              <li key={fix.id} className={`rating-fix${picked.has(fix.id) ? ' on' : ''}`}>
                <button type="button" role="checkbox" aria-checked={picked.has(fix.id)} aria-label={`Include: ${fix.title}`} className="rating-check" onClick={() => toggle(fix.id)}>
                  <span className="box" aria-hidden="true">{picked.has(fix.id) && <Icon name="check" size={13} stroke={3} />}</span>
                </button>
                <span className="rating-points mono">+{fix.points}</span>
                <span className="rating-fix-body">
                  <span className="rating-fix-title">{fix.title}</span>
                  <span className="rating-fix-detail">{fix.detail}</span>
                  <span className="rating-fix-meta">
                    <span className="rating-chip">{categoryName(rating.categories, fix.category)}</span>
                    {fix.effort && <span className="rating-chip"><svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" className="icon"><path d="M12 7v5l3 2M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18" /></svg>{fix.effort}</span>}
                    {fix.where && <span className="rating-file mono">{fix.where}</span>}
                  </span>
                </span>
                <span className="rating-fix-action">
                  <FixAction fixTitle={fix.title} chatID={started[fix.id]} starting={starting.has(fix.id)} onStart={() => startFixes([fix.id])} />
                </span>
              </li>
            ))}
          </ul>
        </section>
      )}

      <footer className="rating-foot">
        <span className="rating-total" aria-live="polite">With {picked.size} picked: <b>{rating.score} → {potential}</b></span>
        <span className="rating-buttons">
          <button type="button" className="button small" disabled={rerating} aria-busy={rerating} onClick={rerate}>
            <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" className="icon"><path d="M4 12a8 8 0 0 1 14-5.3L20 9M20 4v5h-5M20 12a8 8 0 0 1-14 5.3L4 15M4 20v-5h5" /></svg>
            Re-rate
          </button>
          <button type="button" className="button small" aria-expanded={reportOpen} onClick={() => setReportOpen(true)}>Full report</button>
          {rating.fixes.length > 0 && (
            <button type="button" className="button small primary" disabled={toLaunch.length === 0} onClick={() => startFixes(toLaunch)}>
              {toLaunch.length === 0 ? 'Pick fixes' : `Fix ${toLaunch.length} with agent${toLaunch.length === 1 ? '' : 's'}`}
            </button>
          )}
        </span>
      </footer>
      {reportOpen && <ReportDrawer ratingID={rating.ratingId} onClose={() => setReportOpen(false)} />}
    </article>
  )
}

function Gauge({ score, gain, bandName, tone }: { score: number; gain: number; bandName: string; tone: string }) {
  const id = useId().replace(/:/g, '')
  return (
    <div className="rating-gauge">
      <svg width="180" height="168" viewBox="0 0 180 168" role="img" aria-label={`Agent readiness ${score} out of 100, ${bandName}`}>
        <defs>
          <linearGradient id={`${id}g`} x1="0" y1="1" x2="1" y2="0">
            <stop offset="0" style={{ stopColor: 'var(--build)' }} />
            <stop offset="0.55" style={{ stopColor: 'var(--accent)' }} />
            <stop offset="1" style={{ stopColor: 'var(--done)' }} />
          </linearGradient>
          <filter id={`${id}b`} x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="3" /></filter>
        </defs>
        <path d={ARC} pathLength={100} fill="none" strokeWidth="12" strokeLinecap="round" style={{ stroke: 'var(--fill2)' }} />
        {gain > 0 && <path className="rating-gauge-gain" d={ARC} pathLength={100} fill="none" strokeWidth="12" strokeDasharray={`${gain} 100`} strokeDashoffset={-score} style={{ stroke: 'var(--accent)' }} opacity="0.28" />}
        {score > 0 && <>
          <path d={ARC} pathLength={100} fill="none" stroke={`url(#${id}g)`} strokeWidth="12" strokeLinecap="round" strokeDasharray={`${score} 100`} filter={`url(#${id}b)`} opacity="0.45" />
          <path d={ARC} pathLength={100} fill="none" stroke={`url(#${id}g)`} strokeWidth="12" strokeLinecap="round" strokeDasharray={`${score} 100`} />
        </>}
        <g strokeWidth="2.5" style={{ stroke: 'var(--card)' }}>
          <line x1="61.85" y1="34.76" x2="52.77" y2="16.94" />
          <line x1="140.16" y1="53.56" x2="156.34" y2="41.80" />
          <line x1="151.81" y1="94.86" x2="171.75" y2="96.43" />
        </g>
        <text x="20" y="160" textAnchor="middle" fontSize="10.5" fill="currentColor" className="rating-gauge-label">0</text>
        <text x="160" y="160" textAnchor="middle" fontSize="10.5" fill="currentColor" className="rating-gauge-label">100</text>
      </svg>
      <span className="rating-gauge-center" aria-hidden="true">
        <span className="rating-gauge-score">{score}</span>
        <span className={`rating-gauge-band tone-${tone}`}>{bandName}</span>
      </span>
    </div>
  )
}

function CategoryBars({ categories }: { categories: CategoryGain[] }) {
  return (
    <div className="rating-cats">
      <span className="rating-cats-title">Where the points come from</span>
      <ul aria-label="Points per category">
        {categories.map((category) => {
          const share = (points: number) => `${category.max > 0 ? Math.min(100, points / category.max * 100) : 0}%`
          const ratio = category.max > 0 ? category.points / category.max : 0
          const tone = category.points >= category.max ? 'done' : ratio < 0.65 ? 'build' : 'accent'
          return (
            <li key={category.id} className="rating-cat" aria-label={`${category.name}: ${category.points} of ${category.max}${category.gain ? `, +${category.gain} with picked fixes` : ''}`}>
              <span className="rating-cat-name">{category.name}</span>
              <span className="rating-bar" aria-hidden="true">
                <span className="rating-bar-gain" style={{ width: share(category.points + category.gain) }} />
                <span className={`rating-bar-fill fill-${tone}`} style={{ width: share(category.points) }} />
              </span>
              <span className="rating-cat-points mono"><span>{category.points}</span><span className="of">/{category.max}</span></span>
            </li>
          )
        })}
      </ul>
      <span className="rating-legend">
        <span><span className="swatch today" />Today</span>
        <span><span className="swatch picked" />With the fixes you picked</span>
      </span>
    </div>
  )
}

function FixAction({ fixTitle, chatID, starting, onStart }: { fixTitle: string; chatID: number | undefined; starting: boolean; onStart: () => void }) {
  const openChat = useApp((state) => state.openChat)
  if (chatID !== undefined) {
    return (
      <a className="rating-started" href={`#chat-${chatID}`} aria-label={`Started: open the chat for ${fixTitle}`}
        onClick={(event) => { event.preventDefault(); openChat(chatID) }}>
        Started<Icon name="chevronRight" size={14} stroke={2} />
      </a>
    )
  }
  return (
    <button type="button" className="button small rating-fix-button" disabled={starting} aria-busy={starting} aria-label={`Fix with agent: ${fixTitle}`} onClick={onStart}>
      {starting ? 'Starting…' : 'Fix with agent'}
    </button>
  )
}

function ReportDrawer({ ratingID, onClose }: { ratingID: number; onClose: () => void }) {
  const run = useApp((state) => state.run)
  const [detail, setDetail] = useState<RepoRatingDetail | null>(null)
  const [failed, setFailed] = useState(false)

  useEffect(() => {
    let live = true
    void run((commands) => commands.repoRating(ratingID), 'Couldn’t open the report').then((value) => {
      if (!live) return
      if (value) setDetail(value)
      else setFailed(true)
    })
    return () => { live = false }
  }, [ratingID])

  useEffect(() => {
    const close = (event: KeyboardEvent) => { if (event.key === 'Escape') onClose() }
    window.addEventListener('keydown', close)
    return () => window.removeEventListener('keydown', close)
  }, [onClose])

  return createPortal(
    <>
      <button type="button" className="scrim" aria-label="Close the report" tabIndex={-1} onClick={onClose} />
      <aside className="drawer report-drawer" role="dialog" aria-modal="true" aria-label="Full report">
        <div className="drawer-header">
          <h2 className="drawer-title">Full report</h2>
          <IconButton label="Close report" icon="close" className="muted" onClick={onClose} />
        </div>
        <div className="drawer-body report-body">
          {detail ? <Markdown text={detail.report || 'The Commander didn’t write a report for this rating.'} />
            : <p className="drawer-empty">{failed ? 'The report couldn’t be loaded.' : 'Loading the report…'}</p>}
        </div>
      </aside>
    </>,
    document.body,
  )
}
