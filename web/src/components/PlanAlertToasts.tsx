import { useEffect, useRef, useState } from 'react'
import { machineName } from '../health'
import {
  alertBody, alertTitle, askForNotifications, declineNotifications, notifyInBrowser, shouldOfferNotifications, takeUnseenStored,
} from '../planAlerts'
import type { PlanLimitAlert } from '../protocol'
import { useApp } from '../store'
import { IconButton } from '../ui'

export const TOAST_LIFETIME_MS = 12000

export function PlanAlertToasts() {
  const alerts = useApp((state) => state.live.planAlerts)
  const daemonID = useApp((state) => state.daemonID)
  const machine = useApp((state) => machineName(state.live.hostName, state.daemonName))
  const [toasts, setToasts] = useState<PlanLimitAlert[]>([])
  const [offering, setOffering] = useState(false)
  const timers = useRef(new Map<string, ReturnType<typeof setTimeout>>())

  function dismiss(id: string) {
    clearTimeout(timers.current.get(id))
    timers.current.delete(id)
    setToasts((current) => current.filter((toast) => toast.id !== id))
  }

  useEffect(() => {
    if (!daemonID || alerts.length === 0) return
    const fallback = takeUnseenStored(alerts, daemonID).filter((alert) => !notifyInBrowser(alert, machine, daemonID))
    if (fallback.length === 0) return
    setToasts((current) => [...current, ...fallback.filter((alert) => !current.some((toast) => toast.id === alert.id))])
    for (const alert of fallback) timers.current.set(alert.id, setTimeout(() => dismiss(alert.id), TOAST_LIFETIME_MS))
    if (shouldOfferNotifications()) setOffering(true)
  }, [alerts, daemonID])

  useEffect(() => () => timers.current.forEach(clearTimeout), [])

  if (toasts.length === 0 && !offering) return null
  return (
    <section className="plan-toasts" aria-label="Plan limit alerts">
      {toasts.map((alert) => (
        <div key={alert.id} className="plan-toast" role="status">
          <div className="plan-toast-text">
            <strong>{alertTitle(alert)}</strong>
            <span>{machine} · {alertBody(alert)}</span>
          </div>
          <IconButton label={`Dismiss ${alertTitle(alert)}`} icon="close" className="muted" onClick={() => dismiss(alert.id)} />
        </div>
      ))}
      {offering && (
        <div className="plan-toast offer" role="group" aria-label="Plan limit notifications">
          <div className="plan-toast-text">
            <strong>Get these as notifications?</strong>
            <span>Saturn can alert you at 25, 50 and 75% of your plan limits even when this tab is in the background.</span>
          </div>
          <div className="plan-toast-actions">
            <button type="button" className="button" onClick={() => { declineNotifications(); setOffering(false) }}>Not now</button>
            <button type="button" className="button primary" onClick={() => { void askForNotifications().finally(() => setOffering(false)) }}>Turn on</button>
          </div>
        </div>
      )}
    </section>
  )
}
