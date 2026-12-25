<p align="center">
  <img src="site/shared/icons/columns-light.png" alt="" width="96" height="96">
</p>

<h1 align="center">OpenBoard</h1>

<p align="center"><b>Plan. Organize. Execute.</b><br>
A small, native project manager for one person, on your Mac, with room for your AI agents.</p>

<p align="center">
  <a href="https://github.com/igorsyrbu/openboard/releases/latest/download/OpenBoard.dmg">Download for Mac</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="https://igorsyrbu.github.io/openboard/">Website</a>
</p>

<p align="center"><img src="site/shared/shots/readme-board.webp" alt="OpenBoard: a project's board in Kanban, with its modules and labels in the sidebar on a lavender theme." width="900"></p>

OpenBoard stores your boards locally by default. You can export them as JSON or use
[encrypted sync](Sync/README.md) with a paired iPhone.

| The whole app | CPU when idle | Memory when idle | Accounts to make |
| --- | --- | --- | --- |
| 5.1 MB | 0.03% | 45 MB | 0 |

The installed release includes the agent command. Idle CPU and memory were measured on a MacBook Air
(M1, 16 GB) with sample data a minute after launch with the window open.

## Features

- **Kanban or List.** Backlog as the first column, your own lanes after it. Drag a card and the
  lane makes room; reorder list rows within or between lanes. ⌘] and ⌘[ move a task a lane,
  ⌘↩ marks it done. Sort by creation date, priority, due date, or title; filter by due date and properties.
- **Work items** with four types, five priorities, colored labels, due dates, modules, and notes.
  Rename in place with ⇧⌘R. Stable IDs remain available to agents and exports.
- **Task details** open in the center with Details and **History**: every change to a work item, one
  entry per change, what it was and what it became, with the time.
- **Projects as spaces.** The sidebar shows one project at a time: Overview, Work items, Modules,
  and Labels, then pins and folding sections. Swipe two fingers to the next project (⌥⌘→, ⌃1–⌃9)
  and the window takes its colors.
- **A theme per project**: up to three colors, a light or dark sidebar, transparency, and grain,
  with an SF Symbol or any emoji as its icon (⇧⌘T, ⌃⌘I).
- **Home** (⌘0): what's overdue, due this week, and in progress across every project. Each
  project's Overview, Modules, and Labels show how much is done.
- **⌘K** searches every project (titles, ids, notes, labels, modules; words in any order, any
  language) and runs commands.
- **Window**: ⌘S hides the sidebar and the window buttons with it, and it peeks in from the left
  edge; the sidebar resizes by its edge; the page sits in a frame on the theme (⌥⌘F). Liquid Glass
  on macOS 26, with glass or solid cards.
- **Archive** work items: off the board and out of search, history kept, back in a click.
- **Your data**: one SQLite file, export everything or one project as JSON (⇧⌘E, ⌥⌘E), import
  merged or replacing (⇧⌘I), and a daily JSON backup.
- **Markdown editor**: live formatting, slash commands for headings, lists, checklists, quotes,
  code, dividers, links, and remote image previews. New task titles take focus immediately.
- **Attachments.** Click Attach file (⇧⌘A), drag from Finder, or paste an image, PDF or UTF-8
  text file into a note. Each file can be up to 10 MiB. Click a document to preview it in
  Quick Look or use its download button to save a copy. Double-click an image to zoom.
- **Settings**: a category sidebar for general preferences, appearance, sidebar, cards, layout,
  data, and app icons.
- **Agents**: the `openboard` command and its MCP server let Claude, Codex, or any agent list,
  add, edit, move, and archive work items. The app shows each change within a second. See
  [AGENTS.md](AGENTS.md).
- **Keyboard first**: every action has a menu item and a shortcut.

Try it with test data: File › Import… and pick `samples/sample-data.json`.

## Install

**Download** the [latest DMG](https://github.com/igorsyrbu/openboard/releases/latest/download/OpenBoard.dmg),
open it, and drag OpenBoard into Applications. The app isn't notarized, so the first time you open
it macOS says it can't check the developer: open System Settings › Privacy & Security, scroll
down, and click **Open Anyway**. You only do this once.

Updates will install themselves in a later release. Until then, download the new DMG from
[Releases](https://github.com/igorsyrbu/openboard/releases) and replace the app; your data stays
where it is.

## Build from source

Requirements: macOS 15 or later, the Xcode Command Line Tools (`xcode-select --install`), and
Rust (`brew install rustup && rustup default stable`). Xcode itself isn't needed.

```bash
git clone https://github.com/igorsyrbu/openboard
cd openboard
./build.sh --open
```

This builds the Rust core, generates the Swift bindings, builds the app, installs it to
`~/Applications/OpenBoard.app`, and links the agent command to `~/.local/bin/openboard`.
`./build.sh --dmg` also writes `dist/OpenBoard-<version>.dmg`; `./build.sh --clean` removes all
build output.

## Agents

```bash
openboard help                                  # the guide, for people and agents
openboard add WEB "Fix the footer links" --label Bug
claude mcp add openboard -- openboard mcp       # or any MCP client
```

Agents use the same names and rules as the app, and archive instead of delete. The full guide is
[AGENTS.md](AGENTS.md).

## How it's built

```text
SwiftUI app (Sources/OpenBoard)
   |  generated Swift bindings (UniFFI)
Rust core (core/): models, rules, SQLite, export and import, the agent command
```

Local data lives in `~/Library/Application Support/OpenBoard/OpenBoard.sqlite`. A promoted
workspace uses `Live/OpenBoard.sqlite` in the same folder and retains the original as a fallback. The website is in
[site/](site/README.md). The second half of [AGENTS.md](AGENTS.md) is the map of the code and its
rules, for people and agents changing it.

## Contributing

Issues and pull requests are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
