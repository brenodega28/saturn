import { useCallback, useEffect, useState } from 'react'
import { PlanAlertToasts } from './components/PlanAlertToasts'
import type { SnapshotReader } from './replica'
import { ChatScreen } from './screens/Chat'
import { ChatsDrawer } from './screens/ChatsDrawer'
import { DetailsDrawer } from './screens/DetailsDrawer'
import { MachineScreen } from './screens/MachineScreen'
import { Pairing } from './screens/Pairing'
import { ReviewChanges } from './screens/ReviewChanges'
import { selectIsEmpty, useApp } from './store'
import { AvatarDefs } from './ui'

export interface AppProps {
  socketURL: (token: string, daemonID?: string) => string
  readSnapshot: SnapshotReader
  socket?: (url: string) => WebSocket
  delays?: number[]
}

function useMedia(query: string): boolean {
  const [matches, setMatches] = useState(() => typeof window.matchMedia === 'function' && window.matchMedia(query).matches)
  useEffect(() => {
    if (typeof window.matchMedia !== 'function') return
    const media = window.matchMedia(query)
    const update = () => setMatches(media.matches)
    media.addEventListener?.('change', update)
    return () => media.removeEventListener?.('change', update)
  }, [query])
  return matches
}

export function App({ socketURL, readSnapshot, socket, delays }: AppProps) {
  const token = useApp((state) => state.token)
  const status = useApp((state) => state.status)
  const statusDetail = useApp((state) => state.statusDetail)
  const setToken = useApp((state) => state.setToken)
  const [revoked, setRevoked] = useState(false)

  useEffect(() => {
    if (!token) return
    useApp.getState().connect({ url: socketURL(token), fleetURL: (daemonID) => socketURL(token, daemonID), token, readSnapshot, socket, delays })
    const online = () => Object.values(useApp.getState().sessions).forEach((session) => session.connection.reconnectNow())
    window.addEventListener('online', online)
    return () => {
      window.removeEventListener('online', online)
      useApp.getState().disconnect()
    }
  }, [token])

  if (status === 'unauthorized' && !revoked) setRevoked(true)

  if (!token) {
    return <Pairing onPaired={(value) => { setRevoked(false); setToken(value) }}
      reason={revoked || status === 'unauthorized' ? 'This device isn’t paired any more. Pair it again from Saturn › Settings › Remote access on your Mac.' : undefined} />
  }
  if (status === 'refused') {
    return <main className="pairing"><form><h1>Can’t connect</h1><p>{statusDetail}</p></form></main>
  }
  return <Workspace />
}

function Workspace() {
  const ready = useApp((state) => Boolean(state.session?.replica.isReady) || state.version > 0)
  const drawer = useApp((state) => state.drawer)
  const composing = useApp((state) => state.composing)
  const chatID = useApp((state) => state.chatID)
  const reviewing = useApp((state) => state.reviewing)
  const machineOpen = useApp((state) => state.machineOpen)
  const empty = useApp(selectIsEmpty)
  const dockLeft = useMedia('(min-width: 900px)')
  const dockRight = useMedia('(min-width: 1280px)')

  const handleNewChat = useCallback(() => useApp.getState().setComposing(true), [])
  const handleComposed = useCallback(() => useApp.getState().setComposing(false), [])
  const closeDrawer = useCallback(() => useApp.getState().setDrawer('none'), [])

  useEffect(() => {
    const close = (event: KeyboardEvent) => {
      if (event.key !== 'Escape') return
      const current = useApp.getState()
      if (current.machineOpen) current.closeMachine()
      else if (current.reviewing) current.setReviewing(false)
      else current.setDrawer('none')
    }
    window.addEventListener('keydown', close)
    return () => window.removeEventListener('keydown', close)
  }, [])

  if (!ready) {
    return (
      <div className="app"><AvatarDefs /><p className="loading" role="status">Connecting to Orbit…</p></div>
    )
  }
  const showLeft = drawer === 'left' || dockLeft
  const showRight = drawer === 'right' || dockRight
  const scrim = (drawer === 'left' && !dockLeft) || (drawer === 'right' && !dockRight)
  return (
    <div className={`app ${dockLeft ? 'docked-left' : ''} ${dockRight ? 'docked-right' : ''}`}>
      <AvatarDefs />
      {showLeft && <ChatsDrawer onNewChat={handleNewChat} />}
      <ChatScreen composing={composing || (empty && chatID === null)} onComposed={handleComposed} />
      {showRight && <DetailsDrawer />}
      {scrim && <button type="button" className="scrim" aria-label="Close panel" tabIndex={-1} onClick={closeDrawer} />}
      {reviewing && <ReviewChanges />}
      {machineOpen && <MachineScreen />}
      <PlanAlertToasts />
    </div>
  )
}
