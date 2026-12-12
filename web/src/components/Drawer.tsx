import type { ReactNode } from 'react'
import { useEffect } from 'react'
import { createPortal } from 'react-dom'
import { IconButton } from '../ui'

interface Props {
  title: string
  scrimLabel: string
  closeLabel: string
  scrimClass?: string
  drawerClass: string
  bodyClass: string
  onClose: () => void
  children: ReactNode
}

export function Drawer({ title, scrimLabel, closeLabel, scrimClass, drawerClass, bodyClass, onClose, children }: Props) {
  useEffect(() => {
    const close = (event: KeyboardEvent) => { if (event.key === 'Escape') onClose() }
    window.addEventListener('keydown', close)
    return () => window.removeEventListener('keydown', close)
  }, [onClose])

  return createPortal(
    <>
      <button type="button" className={scrimClass ? `scrim ${scrimClass}` : 'scrim'} aria-label={scrimLabel} tabIndex={-1} onClick={onClose} />
      <aside className={`drawer ${drawerClass}`} role="dialog" aria-modal="true" aria-label={title}>
        <div className="drawer-header">
          <h2 className="drawer-title">{title}</h2>
          <IconButton label={closeLabel} icon="close" className="muted" onClick={onClose} />
        </div>
        <div className={`drawer-body ${bodyClass}`}>{children}</div>
      </aside>
    </>,
    document.body,
  )
}
