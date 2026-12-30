---
title: Project management tools with permission gating
status: in-progress
version: 1
workers:
  - {role: developer, name: Projects Dev, reason: "Adds the tools, authorization, the once-only permission gate and the small card and settings changes", model: opus, model_reason: Engine and permission work}
  - {role: code-reviewer, name: Reviewer, reason: "Checks the gate can't be bypassed or remembered and that nothing deletes folders", model: opus, model_reason: Permission safety needs a careful read}
  - {role: qa-tester, name: QA, reason: "Runs the suites, exercises the flow through the daemon and takes screenshots", skills: [qa-engineer], model: sonnet, model_reason: Well-scoped check}
owner: ""
linked_runs: [148]
created: 2026-12-30
brief: "The General can create, open, clone, rename, change settings, close and forget any project in the sidebar. A Commander can do the same edits and removals to its own project only. Every action asks you first, every time."
---

## Summary

Add Saturn MCP tools that let agents manage the projects in the sidebar by wrapping the existing Orbit commands (project.open, project.clone, project.rename, project.updateSettings, project.close, project.forget). Who can do what: the General can use all of them on any local project. A project's Commander can rename, update settings, close and forget only its own project, and any other project id is refused. Pilots and crew agents get none of these tools. Every call is gated by a new permission capability, manage_projects. It always raises a permission card describing the exact action. The answer is never remembered: it's once-scoped, unaffected by 'allow similar', and can't be set to auto-allow in Permissions settings. The tool returns at once saying it's waiting for the user. On Allow, Saturn runs the action and messages the agent with the result. On Deny, it messages the denial. create_project makes a brand-new project: mkdir plus git init plus an empty initial commit so the base branch exists, then opens it. It refuses an existing non-empty path. Nothing ever deletes a project's folder on disk.

## Interfaces

- MCP tool open_project {path} (General only): opens an existing local git folder via project.open.
- MCP tool clone_project {url, destination} (General only): via project.clone.
- MCP tool create_project {name, parent_directory} (General only): creates <parent>/<name>, then git init, an empty initial commit, then project.open. Refuses when the path exists and isn't empty.
- MCP tool rename_project {project, name}: via project.rename.
- MCP tool update_project_settings {project, settings: partial {max_concurrent_agents?, setup_script?, base_port?, idle_cleanup_minutes?, setup_timeout_minutes?, review_capacity?, run_command?, oversight_minutes?}}: merges into the current ProjectSettings via project.updateSettings, with the existing clamping.
- MCP tool close_project {project}: hides it from the sidebar and keeps its chats and data (project.close).
- MCP tool forget_project {project}: removes it from Saturn with its chats and history and keeps the folder (project.forget).
- `project` is a name or id from list_projects. In a Commander chat it defaults to its own project, and any other project is refused with a clear error.
- PermissionCapability.manageProjects = "manage_projects" (title 'Manage projects'). Requests use scope once, are never auto-allowed or remembered, and are hidden or locked to Ask in PermissionsSettingsView.
- The permission card text names the action and the target, for example 'Forget project “api”: removes its chats and history from Saturn; the folder stays on disk.'

## Out of scope

- Deleting project folders on disk
- Projects on SSH hosts (open_remote, machines)
- Pilots or crew agents managing projects
- Editing project config files (.saturn/) through these tools

## Acceptance criteria

- [ ] The General's tool list includes all seven tools. A Commander's includes rename/update_project_settings/close/forget. Pilots and crew get none.
- [ ] A Commander calling any tool on another project is refused without a permission card.
- [ ] Every call creates a once-scoped manage_projects permission card. A second identical call after Allow raises a new card, and an earlier chat-scope allow doesn't skip it.
- [ ] Allow runs the action and the agent receives a message with the result. Deny runs nothing and the agent receives the denial.
- [ ] create_project makes the folder, a git repo with an initial commit, and opens it as a project. It refuses a non-empty existing path.
- [ ] close_project keeps the project's chats in the database. forget_project removes them. Neither touches the folder on disk (tests check the folder still exists).
- [ ] update_project_settings merges partial settings and keeps fields that weren't set.
- [ ] Permissions settings can't set manage_projects to auto-allow.
- [ ] Unit tests for each tool's authorization, gating and effect pass (filtered SaturnCore, under timeout). The unsigned app build succeeds. Light and dark render-view screenshots of a manage_projects permission card. The web client shows the card (phone-width screenshot), or the report shows it renders through the existing generic card.

## Verification

Run the filtered SaturnCore tests for the new tools. Through the daemon, have a General request create_project in a scratch directory, allow it, and confirm the project appears in the project list. Then forget it and confirm the folder remains. Have a Commander try to rename another project and confirm it's refused. Do the unsigned build, render-view screenshots of the card and a web screenshot.
