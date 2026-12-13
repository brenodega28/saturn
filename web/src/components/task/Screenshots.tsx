import { useCallback, useEffect, useState } from 'react'
import { toBase64 } from '../../protocol'
import type { Evidence } from '../../records'
import { selectFocus, useApp } from '../../store'
import { Icon } from '../../ui'

export function Screenshots({ shots }: { shots: Evidence[] }) {
  const [full, setFull] = useState<Evidence | null>(null)
  return (
    <>
      <div className="thumbs" role="group" aria-label="Screenshots">
        {shots.map((shot) => <Thumbnail key={shot.id} shot={shot} onOpen={() => setFull(shot)} />)}
      </div>
      {full && (
        <div className="lightbox" role="dialog" aria-label={`Screenshot: ${full.title}`}>
          <button type="button" className="lightbox-close" aria-label="Close screenshot" onClick={() => setFull(null)}><Icon name="close" size={20} /></button>
          <ScreenshotImage shot={full} className="lightbox-image" />
        </div>
      )}
    </>
  )
}

function Thumbnail({ shot, onOpen }: { shot: Evidence; onOpen: () => void }) {
  return (
    <button type="button" className="thumb" aria-label={`Open screenshot ${shot.title}`} onClick={onOpen}>
      <ScreenshotImage shot={shot} />
      <span className="thumb-title">{shot.title}</span>
    </button>
  )
}

function ScreenshotImage({ shot, className }: { shot: Evidence; className?: string }) {
  const daemonID = useApp((state) => selectFocus(state)?.daemonID)
  const [source, setSource] = useState<string | null>(null)
  const [failed, setFailed] = useState(false)
  const load = useCallback(() => {
    const session = selectFocus(useApp.getState())
    if (!session) return
    setFailed(false)
    session.connection.readFile('evidence', String(shot.id)).then(
      (bytes) => setSource(`data:image/png;base64,${toBase64(bytes)}`),
      () => { setSource(null); setFailed(true) },
    )
  }, [shot.id])
  useEffect(load, [daemonID, load])
  if (failed) return <span className={`thumb-empty thumb-failed ${className ?? ''}`} role="img" aria-label={`Couldn’t load ${shot.title}`}><Icon name="alert" size={16} /></span>
  return source
    ? <img src={source} alt={shot.title} className={className} onError={() => { setSource(null); setFailed(true) }} />
    : <span className="thumb-empty" aria-hidden="true" />
}
