import { useEffect, useRef, useState } from 'react'
import {
  alertBody, alertTitle, askForNotifications, declineNotifications, notifyInBrowser, shouldOfferNotifications, takeUnseenStored,
} from '../planAlerts'
import type { PlanLimitAlert } from '../protocol'
import { selectMachines, useApp, viewName } from '../store'
import { IconButton } from '../ui'

export const TOAST_LIFETIME_MS = 12000

interface Toast {
  key: string
  alert: PlanLimitAlert
  machine: string
}

export function PlanAlertToasts() {
  const machines = useApp(selectMachines)
  const [toasts, setToasts] = useState<Toast[]>([])
  const [offering, setOffering] = useState(false)
  const timers = useRef(new Map<string, ReturnType<typeof setTimeout>>())

  function dismiss(key: string) {
    clearTimeout(timers.current.get(key))
    timers.current.delete(key)
    setToasts((current) => current.filter((toast) => toast.key !== key))
  }

  useEffect(() => {
    const fallback = machines.filter((view) => view.daemonID && view.live.planAlerts.length > 0).flatMap((view) => {
      const machine = viewName(view)
      return takeUnseenStored(view.live.planAlerts, view.daemonID)
        .filter((alert) => !notifyInBrowser(alert, machine, view.daemonID))
        .map((alert): Toast => ({ key: `${view.daemonID}:${alert.id}`, alert, machine }))
    })
    if (fallback.length === 0) return
    setToasts((current) => [...current, ...fallback.filter((toast) => !current.some((shown) => shown.key === toast.key))])
    for (const toast of fallback) timers.current.set(toast.key, setTimeout(() => dismiss(toast.key), TOAST_LIFETIME_MS))
    if (shouldOfferNotifications()) setOffering(true)
  }, [machines])

  useEffect(() => () => timers.current.forEach(clearTimeout), [])

  if (toasts.length === 0 && !offering) return null
  return (
    <section className="plan-toasts" aria-label="Plan limit alerts">
      {toasts.map(({ key, alert, machine }) => (
        <div key={key} className="plan-toast" role="status">
          <div className="plan-toast-text">
            <strong>{alertTitle(alert)}</strong>
            <span>{machine} · {alertBody(alert)}</span>
          </div>
          <IconButton label={`Dismiss ${alertTitle(alert)}`} icon="close" className="muted" onClick={() => dismiss(key)} />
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
