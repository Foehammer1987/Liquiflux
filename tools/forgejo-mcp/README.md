# Forgejo MCP server

A small [MCP](https://modelcontextprotocol.io) server that lets a Claude session work with the
Forgejo server directly: list and open pull requests, read CI runs and their logs, file and
update issues, and commit a patch to a new branch. It replaces the round trip through a shell
on the PC for everyday chores.

One file, no packages to install: `server.mjs` runs on Node 18 or later.

## What it can do

| Area | Tools |
| --- | --- |
| Repositories | `list_repos`, `list_branches`, `list_tags`, `list_commits`, `get_file`, `list_dir` |
| Pull requests | `list_pulls`, `get_pull`, `get_pull_diff`, `create_pull`, `update_pull`, `update_pull_branch` |
| Issues | `list_issues`, `get_issue`, `create_issue`, `update_issue`, `add_comment`, `list_labels`, `create_label`, `list_milestones`, `create_milestone` |
| CI | `get_checks`, `list_runs`, `get_run`, `get_job_log`, `rerun`, `run_workflow` |
| Commits | `commit_patch` (a diff becomes a commit on a branch that is not protected) |
| Anything else | `api_get` (read-only) |

What it will not do:

- Nothing deletes: no tool removes a branch, an issue, a run or a repository.
- `commit_patch` refuses `main`, `master` and `release/*` (change the list with
  `FORGEJO_MCP_PROTECTED`). Work lands on its own branch and goes through a pull request.
- Merging and tagging are off until you switch them on (below). A merge needs the head commit
  that was reviewed and green checks.
- `api_get` only reads, and stays away from keys, hooks, secrets, variables and runners.

## The token

The server reads `FORGEJO_URL` and `FORGEJO_TOKEN` from the environment. On Windows it also
looks in the user's environment variables in the registry, because apps that start MCP servers
usually hand them a trimmed environment. So the token stays where it already lives: it does not
go into a config file.

The token is sent to `FORGEJO_URL` and nowhere else (redirects are not followed), and it is
blanked out of anything a tool returns.

Check the setup without showing either value:

```
node tools/forgejo-mcp/server.mjs --check
```

## Settings

All optional, all environment variables:

| Variable | Meaning |
| --- | --- |
| `FORGEJO_MCP_REPOS` | Repositories the tools may touch, such as `me/app,me/site` or `me/*`. Empty: everything the token reaches. |
| `FORGEJO_MCP_OWNER` | Owner to assume when a tool gets a bare repository name. |
| `FORGEJO_MCP_PROTECTED` | Branches `commit_patch` refuses. Default `main,master,release/*`. |
| `FORGEJO_MCP_ALLOW_MERGE` | `1` adds `merge_pull`. |
| `FORGEJO_MCP_ALLOW_TAGS` | `1` adds `create_tag`. |
| `FORGEJO_MCP_READ_ONLY` | `1` leaves only the tools that read. |

## Adding it to the Claude desktop app

Settings > Developer > Edit Config opens `claude_desktop_config.json`. Add the server (use the
real path of this file on the PC):

```json
{
  "mcpServers": {
    "forgejo": {
      "command": "node",
      "args": ["C:\\path\\to\\tools\\forgejo-mcp\\server.mjs"],
      "env": { "FORGEJO_MCP_OWNER": "your-forgejo-user" }
    }
  }
}
```

Quit the app fully (tray icon too) and start it again. The server shows under
Settings > Developer with its tools.

Claude Code takes the same server with
`claude mcp add forgejo -- node C:\path\to\tools\forgejo-mcp\server.mjs`.

## Tests

```
node --test tools/forgejo-mcp/server.test.mjs
```

The tests use a stand-in for Forgejo; they need no server and no token.
