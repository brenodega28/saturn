import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

describe('Chats drawer', () => {
  it('lists projects with their chats, the Finished row and the machines, with no global merge groups', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    expect(within(drawer).getAllByRole('region').map((region) => region.getAttribute('aria-label'))).toEqual(['Projects', 'monorepo Ready to merge', 'Finished', 'Machines'])
    expect(within(drawer).queryByRole('region', { name: 'Ready to merge' })).toBeNull()
    expect(within(drawer).getByRole('button', { name: 'Collapse monorepo' })).toBeInTheDocument()
    const ready = within(drawer).getByRole('region', { name: 'monorepo Ready to merge' })
    expect(within(ready).getByRole('button', { name: /^Hamburger menu for mobile/ })).toBeInTheDocument()
    const projects = within(within(drawer).getByRole('region', { name: 'Projects' }))
    expect(projects.getByRole('heading', { name: 'Projects 4 Active first' })).toBeInTheDocument()
    const names = projects.getAllByRole('button', { name: /, (Local|SSH)/ }).map((row) => row.getAttribute('aria-label')!.split(',')[0])
    expect(names).toEqual(['monorepo', 'perigee', 'ensemble', 'atlas'])
    expect(projects.getByRole('button', { name: 'perigee, Local, 2 need you' })).toBeInTheDocument()
    expect(projects.getByRole('button', { name: 'ensemble, SSH · dev@buildbox, 1 running' })).toBeInTheDocument()
    const titles = (project: string) => within(projects.getByRole('list', { name: `${project} chats` })).queryAllByRole('button', { name: /,/ }).map((row) => row.querySelector('.name')?.textContent)
    expect(titles('perigee')).toEqual(['Add a CHANGELOG entry for 2.4', 'Let’s work on phase 1'])
    expect(titles('ensemble')).toEqual(['Check the deploy script on the build box'])
    expect(within(drawer).getByRole('button', { name: /^Finished 1 · Closed 1/ })).toBeInTheDocument()
    expect(within(drawer).getByRole('img', { name: 'Stuck · needs you' })).toBeInTheDocument()
    expect(within(drawer).getByText('$0.62')).toBeInTheDocument()
  })

  it('expands and collapses a project with its chevron and remembers it', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    await user.click(within(drawer).getByRole('button', { name: 'Expand atlas' }))
    expect(within(drawer).getByRole('list', { name: 'atlas chats' })).toHaveTextContent('No active task · Chat with Commander')
    expect(localStorage.getItem(`sidebar.projectOpen.${useApp.getState().daemonID}-4`)).toBe('true')
    await user.click(within(drawer).getByRole('button', { name: 'Collapse perigee' }))
    expect(within(drawer).queryByRole('list', { name: 'perigee chats' })).toBeNull()
    expect(localStorage.getItem(`sidebar.projectOpen.${useApp.getState().daemonID}-3`)).toBe('false')
  })

  it('shows a worker dropdown under a chat', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    await user.click(within(within(drawer).getByRole('list', { name: 'ensemble chats' })).getByRole('button', { name: '1 subtask · 0 done' }))
    expect(within(drawer).getByText('Read the deploy script and list what breaks')).toBeInTheDocument()
    expect(within(drawer).getByText('Running')).toBeInTheDocument()
  })

  it('filters to what needs you, lists only those chats and restores on a second tap', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    const toggle = within(drawer).getByRole('button', { name: 'Needs you, 2 waiting' })
    await user.click(toggle)
    expect(toggle).toHaveAttribute('aria-pressed', 'true')
    expect(localStorage.getItem('sidebar.needsYouOnly')).toBe('true')
    const projects = within(within(drawer).getByRole('region', { name: 'Projects' }))
    expect(projects.getByRole('heading', { name: 'Needs you 1 Tap again to show all' })).toBeInTheDocument()
    expect(projects.getAllByRole('button', { name: /, (Local|SSH)/ })).toHaveLength(1)
    expect(within(projects.getByRole('list', { name: 'perigee chats' })).getAllByRole('button', { name: /,/ })).toHaveLength(2)
    expect(within(drawer).queryByRole('region', { name: 'Finished' })).toBeNull()
    await user.click(toggle)
    expect(localStorage.getItem('sidebar.needsYouOnly')).toBe('false')
    expect(projects.getAllByRole('button', { name: /, (Local|SSH)/ })).toHaveLength(4)
  })

  it('opens the Commander chat from the project row and opens it from an empty project', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    await user.click(within(drawer).getByRole('button', { name: 'Expand atlas' }))
    await user.click(within(within(drawer).getByRole('list', { name: 'atlas chats' })).getByRole('button', { name: 'Chat with Commander' }))
    expect(useApp.getState().composing).toBe(false)
    await waitFor(() => expect(lastCommand('chat.mainChat')?.args).toEqual({ projectID: 4 }))
    await waitFor(() => expect(useApp.getState().chatID).not.toBeNull())
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    await user.click(within(screen.getByRole('navigation', { name: 'Chats' })).getByRole('button', { name: /^monorepo, (Local|SSH)/ }))
    expect(useApp.getState().chatID).toBe(11)
    expect(screen.queryByRole('navigation', { name: 'Chats' })).not.toBeInTheDocument()
  })

  it('opens the first chat in drawer order when none is chosen', async () => {
    server = await startFixture()
    await renderApp(server, null)
    expect(await screen.findByRole('heading', { name: 'Hamburger menu for mobile', level: 1 })).toBeInTheDocument()
  })

  it('filters by search and opens a tapped chat', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    await user.type(within(drawer).getByRole('searchbox', { name: 'Search chats and projects' }), 'deploy')
    expect(within(drawer).queryByRole('button', { name: /^perigee/ })).toBeNull()
    await user.click(within(drawer).getByRole('button', { name: /Check the deploy script/ }))
    expect(screen.queryByRole('navigation', { name: 'Chats' })).not.toBeInTheDocument()
    expect(screen.getByRole('heading', { name: 'Check the deploy script on the build box' })).toBeInTheDocument()
    await waitFor(() => expect(lastCommand('chat.markViewed')?.args).toEqual({ chatID: 4 }))
  })
})
