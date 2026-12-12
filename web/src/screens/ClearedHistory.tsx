import { useEffect, useState } from 'react'
import { createPortal } from 'react-dom'
import { clockTime } from '../format'
import type { ClearedMessageWire, ClearedSectionWire } from '../protocol'
import type { AgentKind } from '../records'
import { KIND_NAMES } from '../records'
import { selectFocus, useApp } from '../store'
import { Avatar, IconButton } from '../ui'

export function ClearedHistoryEntry({ chatID, kind }: { chatID: number; kind: AgentKind }) {
  const [open, setOpen] = useState(false)
  return (
    <div className="cleared-history-entry">
      <button type="button" className="link-button" aria-expanded={open} onClick={() => setOpen(true)}>Cleared history</button>
      {open && <ClearedHistoryDrawer chatID={chatID} kind={kind} onClose={() => setOpen(false)} />}
    </div>
  )
}

export function clearedTitle(clearedAt: Date): string {
  const day = clearedAt.toLocaleDateString(undefined, { month: 'short', day: 'numeric' })
  return `Cleared ${day} · ${clockTime(clearedAt)}`
}

function ClearedHistoryDrawer({ chatID, kind, onClose }: { chatID: number; kind: AgentKind; onClose: () => void }) {
  const [sections, setSections] = useState<ClearedSectionWire[] | null>(null)
  const [failed, setFailed] = useState(false)

  useEffect(() => {
    let live = true
    const commands = selectFocus(useApp.getState())?.commands
    if (!commands) return
    commands.clearedHistory(chatID).then(
      (reply) => { if (live) setSections(reply.sections ?? []) },
      () => { if (live) setFailed(true) },
    )
    return () => { live = false }
  }, [chatID])

  useEffect(() => {
    const close = (event: KeyboardEvent) => { if (event.key === 'Escape') onClose() }
    window.addEventListener('keydown', close)
    return () => window.removeEventListener('keydown', close)
  }, [onClose])

  return createPortal(
    <>
      <button type="button" className="scrim" aria-label="Close cleared history" tabIndex={-1} onClick={onClose} />
      <aside className="drawer report-drawer" role="dialog" aria-modal="true" aria-label="Cleared history">
        <div className="drawer-header">
          <h2 className="drawer-title">Cleared history</h2>
          <IconButton label="Close cleared history" icon="close" className="muted" onClick={onClose} />
        </div>
        <div className="drawer-body cleared-history-body">
          {sections === null && <p className="drawer-empty">{failed ? 'Cleared history couldn’t be loaded.' : 'Loading cleared history…'}</p>}
          {sections?.length === 0 && <p className="drawer-empty">Nothing has been cleared in this chat.</p>}
          {sections?.map((section) => <ClearedSection key={section.clearedAt} section={section} kind={kind} />)}
        </div>
      </aside>
    </>,
    document.body,
  )
}

function ClearedSection({ section, kind }: { section: ClearedSectionWire; kind: AgentKind }) {
  const title = clearedTitle(new Date(section.clearedAt))
  return (
    <section className="cleared-section" aria-label={title}>
      <h3 className="cleared-section-title">{title}</h3>
      {section.messages.map((message, index) => <ClearedMessage key={message.id ?? index} message={message} kind={kind} />)}
    </section>
  )
}

function ClearedMessage({ message, kind }: { message: ClearedMessageWire; kind: AgentKind }) {
  const kindName = message.kind === 'lead' ? 'agent' : message.kind
  if (kindName === 'user') return <div className="bubble">{message.text}</div>
  if (kindName === 'agent') {
    return (
      <div className="agent-message">
        <span className="agent-byline"><Avatar kind={kind} size={22} /><b>{KIND_NAMES[kind]}</b><span className="time">· {clockTime(new Date(message.createdAt))}</span></span>
        <p className="agent-text">{message.text}</p>
      </div>
    )
  }
  return <p className="note-line">{kindName === 'note' ? message.text : message.title ?? message.kind}</p>
}
