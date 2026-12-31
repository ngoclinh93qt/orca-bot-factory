// The panel <-> worker contract, declared once: plugin/panel.tsx and plugin/worker.ts both read it.
import type { BotState, ChatModel, Check, Editable, Job, JobKind, Live, RepoInfo, StationChange, TeamChange, TeamView } from './core'
import type { Closed, NowView, Opened } from './now'
import type { Choice, News } from './release'
import type { Board, RowEdit, StationEdit } from './team'
export {}

export type Overview = {
  repo: RepoInfo | null
  lines: string[]
  bots: BotState[]
  live: Live | null
  jobs: Job[]
  /** The factory's update: the one version there is to move to, however many steps that takes. */
  update: {
    version: string
    ready: boolean
    /** What is new since the version that runs. */
    news: News[]
    choice: Choice
    skipped: boolean
    /** The version the last update can be taken back to, or null. */
    back: string | null
    /** An update that waits in a pull request, or was cut off. */
    waiting: string
  }
}

declare module 'orca' {
  interface PluginRequests {
    /** Repositories Orca knows, to pick from. */
    'repos.list': { output: { repos: { name: string; path: string }[] } }
    /** Everything the panel shows for one repository (or none yet). */
    'overview.get': { input: { repo: string }; output: Overview }
    'checks.get': { output: { checks: Check[] } }
    'file.get': { input: { repo: string; name: Editable }; output: { text: string | null } }
    'file.save': { input: { repo: string; name: Editable; text: string }; output: { ok: boolean; problems: string[] } }
    /** What to do about a new version for this repository: tell, update by itself, or nothing. */
    'update.choose': { input: { repo: string; choice: Choice }; output: { choice: Choice } }
    /** One press for the whole update: the plugin first when it is behind, then this repository's factory. */
    'update.start': { input: { repo: string }; output: { detail: string } }
    /** Says nothing about this version until tomorrow, or never again. */
    'update.later': { input: { repo: string; skip: boolean }; output: { ok: boolean } }
    /** Starts install.sh, update.sh (or its preview, or the way back), the tests, setup-github.sh or setup-bots.sh; progress comes as `job.changed`. */
    'job.start': { input: { repo: string; kind: JobKind; line?: string }; output: Job }
    'bots.prompt': { output: { prompt: string } }
    'bots.applySouls': { input: { repo: string }; output: { applied: string[]; skipped: string[] } }
    'live.pause': { input: { repo: string; paused: boolean }; output: Live }
    /** The Team view: every bot with its stations, by stage, and the safety limits (read-only). `repo` defaults to
     *  the repository last chosen in either panel. */
    'team.get': { input: { repo?: string }; output: TeamView | null }
    /** What the bots do now: the board, each bot, and their chats. `query` searches every chat, closed ones too. */
    'now.get': { input: { repo?: string; query?: string }; output: NowView | null }
    /** Opens in Orca the chat behind what was pressed. The panel never names a command, and a thread must be that bot's. */
    'chat.open': { input: { repo: string; bot: string; thread?: string; task?: number }; output: Opened }
    /** Closes chats, history kept; 'runs' is every finished run. Orca leaves open what is still in use. */
    'chat.close': { input: { repo: string; chats: 'runs' | { bot: string; id: string }[] }; output: Closed }
    /** One station's new schedule, model chain, effort or precheck: the diff and problems, written only with `apply`. */
    'team.station': { input: { repo: string; key: string; edit: StationEdit; hash: string; apply?: boolean }; output: StationChange }
    /** The whole board: every station row (added, removed, changed), the team and the columns. Checks and diffs it; with
     *  `apply` writes factory/local/stations.tsv and factory/team.json and hands the table to the running scheduler at once. */
    'team.save': { input: { repo: string; rows: RowEdit[]; board: Board; hash: string; boardHash: string; apply?: boolean }; output: TeamChange }
    /** The model and effort one bot's chats use, set in Orca at once (`orca bot set`). Stations keep their own. */
    'bot.setModel': { input: { name: string; model: string; effort: string }; output: ChatModel & { id: string } }
    /** What this panel last set, by bot id. Orca has no command that reads a bot's current model. */
    'bot.models': { output: Record<string, ChatModel> }
    /** A "show this bot" another plugin left for the Team view (Bot Metrics' canvas), taken once. */
    'team.focus': { output: { repo: string; bot: string | null } | null }
    /** Shows the Team panel (from the setup panel's button). */
    'team.open': { output: { opened: boolean; detail: string } }
  }
  interface PluginPanelEvents {
    'job.changed': Job
  }
}
