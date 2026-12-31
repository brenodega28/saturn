#!/usr/bin/env node
// Screenshots of the chat screen and both drawers at 390px in dark and light.
// Usage: node scripts/screenshots.mjs [--url http://127.0.0.1:4173/] [--out ../screenshots]
// When --url is omitted, starts demo-daemon and vite preview on free ephemeral ports automatically.
import { spawn } from 'node:child_process'
import { existsSync, mkdirSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { chromium } from 'playwright-core'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')

function option(name, fallback) {
  const index = process.argv.indexOf(`--${name}`)
  return index >= 0 ? process.argv[index + 1] : fallback
}

function startProcess(command, args, options, readyPattern) {
  return new Promise((resolveReady, rejectReady) => {
    const child = spawn(command, args, { cwd: root, ...options, stdio: ['ignore', 'pipe', 'pipe'] })
    let output = ''
    let settled = false
    const onData = (chunk) => {
      output += chunk.toString()
      const clean = output.replace(/\u001b\[[0-9;]*m/g, '')
      const match = clean.match(readyPattern)
      if (match && !settled) {
        settled = true
        resolveReady({ child, match })
      }
    }
    child.stdout.on('data', onData)
    child.stderr.on('data', onData)
    child.on('error', (error) => {
      if (!settled) { settled = true; rejectReady(error) }
    })
    child.on('exit', (code) => {
      if (!settled) { settled = true; rejectReady(new Error(`${command} ${args.join(' ')} exited (${code}):\n${output}`)) }
    })
  })
}

async function startLocalPreview() {
  if (!existsSync(resolve(root, 'dist/index.html'))) {
    throw new Error('web/dist is missing; run `npm run build` first (or pass --url to a running dev/preview server).')
  }
  const daemon = await startProcess(process.execPath, ['scripts/demo-daemon.mjs', '--port', '0'], { env: process.env }, /Demo daemon on (http:\/\/127\.0\.0\.1:\d+)/)
  const daemonURL = daemon.match[1]
  try {
    const viteBin = resolve(root, 'node_modules/.bin/vite')
    const preview = await startProcess(
      viteBin,
      ['preview', '--host', '127.0.0.1', '--port', '0'],
      { env: { ...process.env, SATURN_REMOTE_URL: daemonURL } },
      /Local:\s+(http:\/\/(?:127\.0\.0\.1|localhost):\d+\/?)/,
    )
    const previewURL = preview.match[1].endsWith('/') ? preview.match[1] : `${preview.match[1]}/`
    return {
      url: previewURL,
      stop: () => {
        preview.child.kill('SIGTERM')
        daemon.child.kill('SIGTERM')
      },
    }
  } catch (error) {
    daemon.child.kill('SIGTERM')
    throw error
  }
}

const explicitURL = option('url', null)
const out = resolve(option('out', 'screenshots'))
mkdirSync(out, { recursive: true })

const local = explicitURL ? null : await startLocalPreview()
const url = explicitURL ?? local.url

const browser = await chromium.launch({ channel: 'chrome', headless: true }).catch(() => chromium.launch({ headless: true }))
const problems = []

try {

async function open(scheme, width, offersNotifications = false) {
  const context = await browser.newContext({ viewport: { width, height: 844 }, deviceScaleFactor: 3, colorScheme: scheme, isMobile: true, hasTouch: true })
  const page = await context.newPage()
  if (offersNotifications) await page.addInitScript(() => Object.defineProperty(Notification, 'permission', { get: () => 'default' }))
  await page.goto(url)
  await page.evaluate(() => localStorage.setItem('saturn.remoteToken', 'demo-token'))
  await page.goto(url)
  await page.getByRole('heading', { name: 'Hamburger menu for mobile', level: 1 }).waitFor()
  await page.waitForTimeout(400)
  return { context, page }
}

async function planAlertToasts(page, scheme) {
  const toasts = page.getByRole('region', { name: 'Plan limit alerts' })
  await toasts.getByRole('status').first().waitFor({ timeout: 5000 })
  if (scheme) {
    await page.waitForTimeout(250)
    await audit(page, `${scheme} plan alert toasts`)
    await page.screenshot({ path: `${out}/plan-alerts-${scheme}.png` })
  }
  const dismiss = toasts.getByRole('button', { name: /^Dismiss / })
  while (await dismiss.count()) await dismiss.first().click()
  const notNow = toasts.getByRole('button', { name: 'Not now' })
  if (await notNow.count()) await notNow.click()
  await toasts.waitFor({ state: 'detached' })
}

async function audit(page, label) {
  const result = await page.evaluate(() => {
    const overflow = document.documentElement.scrollWidth - window.innerWidth
    const small = []
    for (const element of document.querySelectorAll('button, a, input, textarea, [role="tab"]')) {
      const box = element.getBoundingClientRect()
      if (box.width === 0 || box.height === 0 || element.closest('[hidden]')) continue
      const hit = element.matches('.chip, .tab') ? { width: box.width, height: box.height + 12 } : box
      if (hit.height < 44 || (hit.width < 44 && !element.matches('textarea, input'))) small.push(`${element.tagName.toLowerCase()} "${element.getAttribute('aria-label') ?? element.textContent?.trim().slice(0, 30)}" ${Math.round(box.width)}×${Math.round(box.height)}`)
    }
    return { overflow, small }
  })
  if (result.overflow > 0) problems.push(`${label}: page scrolls sideways by ${result.overflow}px`)
  for (const item of result.small) problems.push(`${label}: small target ${item}`)
}

async function fleetShots(page, scheme) {
  try {
    await page.getByRole('button', { name: 'Open chats' }).click()
    const project = page.getByRole('button', { name: /^render-farm, SSH · macserver/ })
    await project.scrollIntoViewIfNeeded()
    await page.waitForTimeout(200)
    await audit(page, `${scheme} fleet sidebar`)
    await page.screenshot({ path: `${out}/fleet-sidebar-${scheme}.png` })
    await page.getByRole('button', { name: /^Move the GPU queue/ }).click()
    await page.getByText(/should long renders keep/).waitFor()
    await page.waitForTimeout(300)
    await audit(page, `${scheme} fleet chat`)
    await page.screenshot({ path: `${out}/fleet-chat-${scheme}.png` })
  } catch (error) {
    problems.push(`${scheme} fleet: ${error.message.split('\n')[0]}`)
  }
}

for (const scheme of ['dark', 'light']) {
  const { context, page } = await open(scheme, 390, true)
  await planAlertToasts(page, scheme)
  await audit(page, `${scheme} chat`)
  await page.screenshot({ path: `${out}/chat-${scheme}.png` })
  const activity = page.getByRole('region', { name: 'Front-end Dev activity' })
  await activity.scrollIntoViewIfNeeded()
  await page.screenshot({ path: `${out}/activity-${scheme}.png` })
  const live = page.getByRole('region', { name: 'Reviewer activity' })
  await live.scrollIntoViewIfNeeded()
  await page.screenshot({ path: `${out}/activity-live-${scheme}.png` })
  await activity.scrollIntoViewIfNeeded()
  const row = activity.getByRole('button', { name: /^Ran tests/ })
  await row.click()
  await page.waitForTimeout(150)
  await audit(page, `${scheme} activity expanded`)
  await activity.scrollIntoViewIfNeeded()
  await page.screenshot({ path: `${out}/activity-expanded-${scheme}.png` })
  await row.click()
  await page.getByRole('button', { name: 'Open chats' }).click()
  await page.waitForTimeout(200)
  await audit(page, `${scheme} chats drawer`)
  await page.screenshot({ path: `${out}/chats-drawer-${scheme}.png` })
  await page.getByRole('button', { name: 'Collapse perigee' }).click()
  await page.waitForTimeout(150)
  await audit(page, `${scheme} chats drawer, merge badge and ready to merge`)
  await page.screenshot({ path: `${out}/chats-drawer-merge-${scheme}.png` })
  await page.getByRole('button', { name: 'Expand perigee' }).click()
  await page.getByRole('button', { name: 'Expand atlas' }).click()
  await page.waitForTimeout(150)
  await page.screenshot({ path: `${out}/chats-drawer-empty-project-${scheme}.png` })
  await page.getByRole('button', { name: 'Collapse atlas' }).click()
  await page.getByRole('region', { name: 'Machines' }).screenshot({ path: `${out}/machines-${scheme}.png` })
  await page.getByRole('region', { name: 'Machines' }).getByRole('button').click()
  const machine = page.getByRole('dialog', { name: 'Machine' })
  await machine.getByRole('heading', { name: 'Studio' }).waitFor()
  await page.setViewportSize({ width: 390, height: 2400 })
  await page.waitForTimeout(300)
  await audit(page, `${scheme} machine idle`)
  await page.screenshot({ path: `${out}/machine-idle-${scheme}.png` })
  await machine.getByRole('button', { name: 'Run again' }).click()
  await machine.getByText(/of 9$/).filter({ hasText: /^Checking.* [4-6] of 9$/ }).waitFor({ timeout: 20000 })
  await audit(page, `${scheme} machine running`)
  await page.screenshot({ path: `${out}/machine-running-${scheme}.png` })
  await machine.getByText(/^Took /).waitFor({ timeout: 30000 })
  await machine.getByRole('button', { name: 'Show top apps' }).click()
  await machine.getByRole('list', { name: 'Top apps by memory' }).waitFor()
  await audit(page, `${scheme} machine done`)
  await page.screenshot({ path: `${out}/machine-done-${scheme}.png` })
  await page.setViewportSize({ width: 390, height: 844 })
  await machine.getByRole('button', { name: 'Back' }).click()
  await page.getByRole('button', { name: 'Open chats' }).click()
  await page.getByRole('button', { name: /^Needs you, \d+ waiting$/ }).click()
  await page.waitForTimeout(200)
  await audit(page, `${scheme} chats drawer, needs you on`)
  await page.screenshot({ path: `${out}/chats-drawer-needs-you-${scheme}.png` })
  await page.getByRole('button', { name: /^Needs you, \d+ waiting$/ }).click()
  await page.getByRole('button', { name: /^Spend & limits,/ }).click()
  await page.getByRole('dialog', { name: 'Spend & limits' }).waitFor()
  await page.waitForTimeout(200)
  await audit(page, `${scheme} spend & limits`)
  await page.screenshot({ path: `${out}/spend-limits-${scheme}.png` })
  await page.getByRole('button', { name: 'Close spend and limits' }).last().click()
  await page.getByRole('button', { name: 'Close chats' }).click()
  await page.getByRole('button', { name: 'Open task details' }).click()
  await page.waitForTimeout(300)
  await audit(page, `${scheme} task`)
  await page.screenshot({ path: `${out}/details-task-${scheme}.png` })
  await page.getByRole('region', { name: 'Checks' }).scrollIntoViewIfNeeded()
  await page.waitForTimeout(150)
  await page.screenshot({ path: `${out}/details-task-checks-${scheme}.png` })
  for (const tab of ['Project', 'Log']) {
    await page.getByRole('tab', { name: tab }).click()
    await page.waitForTimeout(150)
    await audit(page, `${scheme} ${tab.toLowerCase()}`)
    await page.screenshot({ path: `${out}/details-${tab.toLowerCase()}-${scheme}.png` })
  }
  await page.getByRole('button', { name: 'Close details' }).click()
  await page.getByRole('button', { name: 'Open chats' }).click()
  await page.getByRole('button', { name: /^monorepo, (Local|SSH)/ }).click()
  const card = page.getByRole('article', { name: /^Repo rating for/ })
  await card.waitFor()
  await page.waitForTimeout(300)
  await audit(page, `${scheme} repo rating`)
  await page.setViewportSize({ width: 390, height: 2600 })
  await card.scrollIntoViewIfNeeded()
  await page.waitForTimeout(200)
  await card.screenshot({ path: `${out}/repo-rating-${scheme}.png` })
  await page.setViewportSize({ width: 390, height: 844 })
  await card.getByRole('checkbox', { name: /Split the/ }).click()
  await card.getByRole('button', { name: 'Full report' }).click()
  await page.getByRole('dialog', { name: 'Full report' }).getByRole('heading', { name: /Agent readiness/ }).waitFor()
  await page.waitForTimeout(250)
  await audit(page, `${scheme} report drawer`)
  await page.screenshot({ path: `${out}/repo-report-${scheme}.png` })
  await page.getByRole('button', { name: 'Close report' }).click().catch(() => page.keyboard.press('Escape'))
  await page.waitForTimeout(200)
  await page.getByRole('button', { name: 'Open chats' }).click()
  const search = page.getByRole('searchbox', { name: 'Search chats and projects' })
  await search.fill('Tidy the footer')
  await page.getByRole('button', { name: /^Tidy the footer,/ }).click()
  const spec = page.getByRole('region', { name: 'Spec Tidy the footer' })
  await spec.waitFor()
  await page.waitForTimeout(300)
  await audit(page, `${scheme} spec card`)
  await spec.scrollIntoViewIfNeeded()
  await spec.screenshot({ path: `${out}/spec-card-${scheme}.png` })
  await page.getByRole('button', { name: 'Model for Front-end Dev' }).click()
  await page.waitForTimeout(200)
  await audit(page, `${scheme} spec model picker`)
  await spec.screenshot({ path: `${out}/spec-card-model-picker-${scheme}.png` })
  await page.getByRole('button', { name: 'Model for Front-end Dev' }).click()
  await page.getByRole('button', { name: 'Agent for Reviewer' }).click()
  await page.waitForTimeout(200)
  await audit(page, `${scheme} spec agent picker`)
  await spec.screenshot({ path: `${out}/spec-card-agent-picker-${scheme}.png` })
  await page.getByRole('button', { name: 'Agent for Reviewer' }).click()
  for (const [title, state, file] of [['Ship the settings page', 'started', 'spec-card-started'], ['Rewrite the sync engine', 'stopped', 'spec-card-stopped']]) {
    await page.getByRole('button', { name: 'Open chats' }).click()
    await search.fill(title)
    await page.getByRole('button', { name: new RegExp(`^${title},`) }).click()
    const card = page.locator(`[data-state="${state}"]`).first()
    await card.waitFor()
    await page.waitForTimeout(300)
    await audit(page, `${scheme} ${file}`)
    await card.scrollIntoViewIfNeeded()
    await card.screenshot({ path: `${out}/${file}-${scheme}.png` })
  }
  await page.getByRole('button', { name: 'Open chats' }).click()
  await search.fill('Tidy the footer')
  await page.getByRole('button', { name: /^Tidy the footer,/ }).click()
  const roadmap = page.getByRole('region', { name: 'Spec Usage roadmap' })
  await roadmap.scrollIntoViewIfNeeded()
  await audit(page, `${scheme} roadmap spec card`)
  await roadmap.screenshot({ path: `${out}/roadmap-spec-card-${scheme}.png` })
  try {
    await page.getByRole('button', { name: 'Open chats' }).click()
    await search.fill('')
    const majorRow = page.getByRole('button', { name: /^Usage roadmap,/ })
    await majorRow.waitFor({ timeout: 5000 })
    await page.getByRole('button', { name: /3 tasks · 1\/3 merged/ }).click()
    await page.getByRole('list', { name: 'Tasks in this major task' }).waitFor()
    await majorRow.scrollIntoViewIfNeeded()
    await page.waitForTimeout(200)
    await audit(page, `${scheme} major task nesting`)
    await page.screenshot({ path: `${out}/major-task-nesting-${scheme}.png` })
  } catch (error) {
    problems.push(`${scheme} major task nesting: ${error.message.split('\n')[0]}`)
  }
  await page.getByRole('button', { name: 'Close chats' }).click({ timeout: 2000 }).catch(() => {})
  await page.getByRole('button', { name: 'Open chats' }).click()
  await search.fill('Build the usage screen')
  const waitingRow = page.getByRole('button', { name: /^Build the usage screen, Waiting on Add the usage API/ })
  await waitingRow.waitFor()
  await audit(page, `${scheme} waiting task row`)
  await page.screenshot({ path: `${out}/waiting-row-${scheme}.png` })
  await waitingRow.click()
  await page.getByRole('heading', { name: 'Build the usage screen', level: 1 }).waitFor()
  await page.waitForTimeout(300)
  await audit(page, `${scheme} waiting chat heading`)
  await page.screenshot({ path: `${out}/waiting-heading-${scheme}.png` })
  await page.getByRole('button', { name: 'Open chats' }).click()
  await search.fill('')
  await page.getByRole('button', { name: /^monorepo, (Local|SSH)/ }).click()
  const question = page.getByRole('region', { name: 'Question from the chat' })
  await question.waitFor()
  await page.waitForTimeout(300)
  await audit(page, `${scheme} mirrored task cards`)
  await page.getByRole('region', { name: 'Permission request' }).scrollIntoViewIfNeeded()
  await page.screenshot({ path: `${out}/task-cards-live-${scheme}.png` })
  await page.getByRole('link', { name: 'Fix the login redirect' }).first().scrollIntoViewIfNeeded()
  await page.screenshot({ path: `${out}/task-cards-spend-hidden-${scheme}.png` })
  const gate = page.locator('.gate-card:is([data-state="folded"], [data-state="open"])')
  await gate.scrollIntoViewIfNeeded()
  await page.screenshot({ path: `${out}/task-cards-gate-${scheme}.png` })
  await audit(page, `${scheme} gate folded`)
  await gate.screenshot({ path: `${out}/gate-card-folded-${scheme}.png` })
  await gate.getByRole('button', { name: /Details/ }).click()
  await page.waitForTimeout(200)
  await audit(page, `${scheme} gate open`)
  await page.setViewportSize({ width: 390, height: 2000 })
  await page.waitForTimeout(200)
  await gate.screenshot({ path: `${out}/gate-card-open-${scheme}.png` })
  await page.setViewportSize({ width: 390, height: 844 })
  await page.waitForTimeout(200)
  const stopped = page.locator('.gate-card[data-state="stopped"]')
  await stopped.scrollIntoViewIfNeeded()
  await audit(page, `${scheme} gate-card-stopped`)
  await stopped.screenshot({ path: `${out}/gate-card-stopped-${scheme}.png` })
  await page.getByRole('button', { name: 'Open chats' }).click()
  await search.fill('Fix the login redirect')
  await page.getByRole('button', { name: /^Fix the login redirect,/ }).click()
  const spendNote = page.getByRole('log').getByText('This chat has passed $10')
  await spendNote.waitFor()
  await page.waitForTimeout(300)
  await spendNote.scrollIntoViewIfNeeded()
  await audit(page, `${scheme} task spend notice`)
  await page.screenshot({ path: `${out}/task-spend-notice-${scheme}.png` })
  await page.getByRole('button', { name: 'Open chats' }).click()
  await search.fill('Wire the billing hooks')
  await page.getByRole('button', { name: /^Wire the billing hooks,/ }).click()
  const allowed = page.locator('.gate-card[data-state="allowed"]')
  await allowed.waitFor()
  await page.waitForTimeout(300)
  await audit(page, `${scheme} gate-card-allowed`)
  await allowed.scrollIntoViewIfNeeded()
  await allowed.screenshot({ path: `${out}/gate-card-allowed-${scheme}.png` })
  await page.getByRole('button', { name: 'Open chats' }).click()
  await search.fill('')
  await page.getByRole('button', { name: /^monorepo, (Local|SSH)/ }).click()
  await page.getByRole('region', { name: 'Question from the chat' }).waitFor()
  try {
    const planLimit = page.getByRole('region', { name: 'Plan limit' })
    await planLimit.scrollIntoViewIfNeeded({ timeout: 5000 })
    await audit(page, `${scheme} plan limit card`)
    await planLimit.screenshot({ path: `${out}/plan-limit-card-${scheme}.png` })
    await page.getByRole('button', { name: 'Open chats' }).click()
    const badges = page.locator('.provider-badges').first()
    await badges.scrollIntoViewIfNeeded({ timeout: 5000 })
    await page.waitForTimeout(200)
    await audit(page, `${scheme} provider badges`)
    await page.screenshot({ path: `${out}/provider-badges-${scheme}.png` })
    await page.getByRole('button', { name: 'Close chats' }).click()
  } catch (error) {
    problems.push(`${scheme} plan limit: ${error.message.split('\n')[0]}`)
  }
  try {
    const commander = page.getByRole('region', { name: 'Commander activity' }).last()
    await commander.waitFor({ timeout: 5000 })
    await commander.scrollIntoViewIfNeeded()
    await page.waitForTimeout(200)
    await audit(page, `${scheme} commander activity`)
    await page.screenshot({ path: `${out}/commander-activity-${scheme}.png` })
  } catch (error) {
    problems.push(`${scheme} commander activity: ${error.message.split('\n')[0]}`)
  }
  try {
    await page.getByRole('button', { name: 'Open task details' }).click()
    await page.getByRole('tab', { name: 'Task' }).click()
    await page.getByRole('region', { name: 'Main vs origin' }).waitFor({ timeout: 5000 })
    await page.waitForTimeout(300)
    await audit(page, `${scheme} commander details`)
    await page.screenshot({ path: `${out}/details-commander-${scheme}.png` })
    await page.getByRole('button', { name: 'Close details' }).click()
  } catch (error) {
    problems.push(`${scheme} commander details: ${error.message.split('\n')[0]}`)
    await page.getByRole('button', { name: 'Close details' }).click().catch(() => {})
  }
  try {
    await page.getByRole('button', { name: 'Open chats' }).click()
    await page.getByRole('button', { name: /^ensemble, (Local|SSH)/ }).click()
    await page.waitForTimeout(400)
    const queue = page.getByRole('region', { name: 'Merge queue' })
    await queue.waitFor({ timeout: 5000 })
    await audit(page, `${scheme} merge queue`)
    await page.screenshot({ path: `${out}/merge-queue-${scheme}.png` })
    await queue.getByRole('button', { name: /^Remove .* from queue$/ }).first().click()
    await queue.getByRole('group', { name: /^Remove .*\?$/ }).waitFor()
    await page.waitForTimeout(200)
    await audit(page, `${scheme} merge queue remove`)
    await page.screenshot({ path: `${out}/merge-queue-remove-${scheme}.png` })
  } catch (error) {
    problems.push(`${scheme} merge queue: ${error.message.split('\n')[0]}`)
  }
  await page.getByRole('button', { name: 'Open chats' }).click()
  await page.getByRole('button', { name: /^atlas, (Local|SSH)/ }).click()
  const clearedEntry = page.getByRole('button', { name: 'Cleared history' })
  await clearedEntry.waitFor()
  await page.waitForTimeout(300)
  await audit(page, `${scheme} cleared chat`)
  await page.screenshot({ path: `${out}/cleared-chat-${scheme}.png` })
  await page.getByRole('combobox', { name: 'Grill level' }).waitFor()
  await page.locator('.composer').screenshot({ path: `${out}/composer-pickers-${scheme}.png` })
  await page.getByRole('combobox', { name: 'Model' }).selectOption({ label: 'Sonnet 5.5' })
  await page.getByRole('status', { name: 'Saving' }).waitFor()
  await page.locator('.composer').screenshot({ path: `${out}/composer-pickers-pending-${scheme}.png` })
  await clearedEntry.click()
  await page.getByRole('dialog', { name: 'Cleared history' }).getByRole('heading', { level: 3 }).first().waitFor()
  await page.waitForTimeout(300)
  await audit(page, `${scheme} cleared history`)
  await page.screenshot({ path: `${out}/cleared-history-${scheme}.png` })
  await page.getByRole('button', { name: 'Close cleared history' }).last().click()
  try {
    await page.getByRole('button', { name: 'Open chats' }).click()
    await page.getByRole('button', { name: /^Rate-limit the public API/ }).click()
    const question = page.getByRole('region', { name: 'Question from the chat' })
    await question.waitFor()
    const option = question.getByRole('button').filter({ hasText: /per (minute|hour)/ }).first()
    await option.dblclick()
    await page.waitForTimeout(300)
    await audit(page, `${scheme} pending answer`)
    await question.scrollIntoViewIfNeeded()
    await page.screenshot({ path: `${out}/pending-answer-${scheme}.png` })
  } catch (error) {
    problems.push(`${scheme} pending answer: ${error.message.split('\n')[0]}`)
  }
  await fleetShots(page, scheme)
  await context.close()
}

for (const width of [360, 430, 768, 1440]) {
  const { context, page } = await open('dark', width)
  await planAlertToasts(page)
  await audit(page, `${width}px chat`)
  if (width >= 768) await page.screenshot({ path: `${out}/chat-${width}.png` })
  await context.close()
}

console.log(problems.length ? problems.join('\n') : 'No horizontal scroll and no touch targets under 44px.')
console.log(`Screenshots in ${out}`)
} finally {
  await browser.close()
  local?.stop()
}
