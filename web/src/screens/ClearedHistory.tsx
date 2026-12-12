import { useEffect, useState } from 'react'
import { clockTime } from '../format'
import type { ClearedMessageWire, ClearedSectionWire } from '../protocol'
import type { AgentKind } from '../records'
import { KIND_NAMES } from '../records'
import { selectFocus, useApp } from '../store'
import { Drawer } from '../components/Drawer'
import { Avatar } from '../ui'

export function ClearedHistoryEntry({ chatID, kind }: { chatID: number; kind: AgentKind }) {
  const [open, setOpen] = useState(false)
  return (
    <div className="cleared-history-entry">
      <button type="button" className="link-button" aria-expanded={open} onClick={() => setOpen(true)}>Cleared history</button>
      {open && <ClearedHistoryDrawer chatID={chatID} kind={kind} onClose={() => setOpen(false)} />}
    </div>
  )
}

function clearedTitle(clearedAt: Date): string {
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

  return (
    <Drawer title="Cleared history" scrimLabel="Close cleared history" closeLabel="Close cleared history" drawerClass="report-drawer" bodyClass="cleared-history-body" onClose={onClose}>
      {sections === null && <p className="drawer-empty">{failed ? 'Cleared history couldn’t be loaded.' : 'Loading cleared history…'}</p>}
      {sections?.length === 0 && <p className="drawer-empty">Nothing has been cleared in this chat.</p>}
      {sections?.map((section) => <ClearedSection key={section.clearedAt} section={section} kind={kind} />)}
    </Drawer>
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
