// The open pull requests I'm involved in, like GitHub's /pulls/involves page,
// linked to the worktrees that have their branches.
// Props: { repository: "owner/name", folder: its checkout, which can start with ~ }.
//
// A click goes to the pull request's worktree, or opens the context menu when it
// has none: only the menu leaves the app. The menu is this mod too, opened as a
// popup with { menu: true, pr, worktree }.

import { View, div, svg } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { checking, closeOverlay, exec, home, notify, openOverlay, panes, props, run, setShared, shared, spaces, theme, window } from "herdr";
import { isBusy, spaceIn, stackRows, status, worktreeOf, worktreesByBranch } from "./prs.js";

const PULL_REQUESTS_EVERY = 120_000, BUSY_PULL_REQUESTS_EVERY = 30_000, WORKTREES_EVERY = 15_000;
// A narrower sidebar is folded to its rail.
const NARROW = 120;
const INDENT = 12, DEEPEST_INDENT = 3;
// The popup is gone once an item is chosen, so the list makes the worktree.
const CREATE = "pull-requests.create";

const QUERY = `query($search: String!) {
  viewer { login }
  search(query: $search, type: ISSUE, first: 50) {
    nodes { ... on PullRequest {
      number title url isDraft mergeable reviewDecision headRefName isCrossRepository
      baseRefName baseRepository { defaultBranchRef { name } }
      author { login }
      autoMergeRequest { enabledAt }
      reviewRequests(first: 20) { nodes { asCodeOwner } }
      commits(last: 1) { nodes { commit { statusCheckRollup {
        state
        contexts(first: 100) {
          pageInfo { hasNextPage }
          nodes {
            ... on CheckRun { status conclusion checkSuite { workflowRun { runNumber workflow { name } } } }
            ... on StatusContext { state }
          }
        }
      } } } }
    } }
  }
}`;

async function output(command, args, options) {
  const result = await exec(command, args, options);
  if (result.code !== 0) throw new Error((result.stderr || result.stdout).trim() || `${command} failed`);
  return result.stdout;
}

function openOnGitHub(pr) {
  exec("open", [pr.url]);
}

function goTo(worktree) {
  const space = spaceIn(worktree, spaces(), panes());
  if (space) {
    run("space.select", { id: space.id });
  } else {
    run("space.new", { folder: worktree });
  }
}

class Menu {
  constructor(cx) {
    this.selected = 0;
    this.handle = cx.focus_handle();
    this.handle.focus();
  }

  items() {
    const { pr, worktree } = props();
    const worktreeItem = worktree
      ? ["Go to worktree", () => goTo(worktree)]
      : ["Create worktree", () => setShared(CREATE, { number: pr.number, at: Date.now() })];
    return [
      worktreeItem,
      ["Open on GitHub", () => openOnGitHub(pr)],
      ["Copy link", (cx) => cx.write_to_clipboard(pr.url)],
      ["Copy branch name", (cx) => cx.write_to_clipboard(pr.headRefName)],
    ];
  }

  choose(index, cx) {
    this.items()[index][1](cx);
    closeOverlay(props().overlay);
  }

  key(event, cx) {
    const count = this.items().length;
    if (event.key === "down") this.selected = (this.selected + 1) % count;
    else if (event.key === "up") this.selected = (this.selected + count - 1) % count;
    else if (event.key === "enter") this.choose(this.selected, cx);
    else if (event.key === "escape") closeOverlay(props().overlay);
    else return;
    cx.notify();
  }

  render() {
    const t = theme();
    return v_flex().id("menu").track_focus(this.handle).w_full().p(5).bg(t.popover).text_size(12.8).text_color(t.foreground)
      .on_key_down((event, cx) => this.key(event, cx))
      .children(this.items().map(([label], index) =>
        h_flex().id(`item-${index}`).h(31).px(8).rounded(7).items_center().cursor_pointer()
          .when(index === this.selected, (el) => el.bg(t.selected))
          .hover((s) => s.bg(t.hover))
          .on_click((_event, cx) => this.choose(index, cx))
          .child(label)));
  }
}

export default class PullRequests extends View {
  init(_props, cx) {
    if (props()?.menu) {
      this.menu = new Menu(cx);
      return;
    }
    this.pullRequests = [];
    this.worktrees = {};
    this.creating = new Set();
    this.loading = false;
    this.error = null;
    this.width = 0;
    if (checking()) return;

    this.refresh(cx);
    cx.timer.every(BUSY_PULL_REQUESTS_EVERY, (cx) => { if (window()?.visible && this.isStale()) this.refresh(cx); });
    cx.timer.every(WORKTREES_EVERY, (cx) => { if (window()?.visible) this.refreshWorktrees(cx); });
  }

  folder() {
    return props().folder.replace(/^~/, home());
  }

  isStale() {
    return this.pullRequests.some(isBusy) || Date.now() - this.refreshedAt >= PULL_REQUESTS_EVERY;
  }

  refresh(cx) {
    if (this.loading) return;
    this.loading = true;
    this.refreshedAt = Date.now();
    this.refreshWorktrees(cx);
    cx.spawn(async (cx) => {
      try {
        const search = `repo:${props().repository} is:pr is:open involves:@me sort:created-desc`;
        const response = await output("gh", ["api", "graphql", "-f", `search=${search}`, "-f", `query=${QUERY}`], { timeout: 30_000 });
        const { data } = JSON.parse(response);
        this.me = data.viewer.login;
        this.pullRequests = data.search.nodes;
        this.error = null;
      } catch (error) {
        this.error = error.message;
      }
      this.loading = false;
      cx.notify();
    });
    cx.notify();
  }

  refreshWorktrees(cx) {
    cx.spawn(async (cx) => {
      try {
        await this.readWorktrees();
      } catch (error) {
        this.error = error.message;
      }
      cx.notify();
    });
  }

  async readWorktrees() {
    this.worktrees = worktreesByBranch(await output("git", ["worktree", "list", "--porcelain"], { cwd: this.folder() }));
  }

  open(pr) {
    const worktree = worktreeOf(pr, this.worktrees);
    if (worktree) {
      goTo(worktree);
    } else {
      this.openMenu(pr);
    }
  }

  openMenu(pr) {
    const worktree = worktreeOf(pr, this.worktrees);
    openOverlay({ mod: "pull-requests", kind: "popup", width: 190, height: 136, props: { menu: true, pr, worktree } });
  }

  // A fork's branch can have the name of an unrelated local one, so it gets a
  // pr-<number> branch from bin/worktree. Both ways run wt's hooks.
  create(pr, cx) {
    if (this.creating.has(pr.number)) return;
    this.creating.add(pr.number);
    cx.notify();
    cx.spawn(async (cx) => {
      const options = { cwd: this.folder(), timeout: 600_000 };
      try {
        if (pr.isCrossRepository) {
          await output("worktree", ["pr", String(pr.number)], options);
        } else {
          await output("wt", ["switch", `pr:${pr.number}`, "--no-cd", "--yes"], options);
        }
        await this.readWorktrees();
        const worktree = worktreeOf(pr, this.worktrees);
        if (!worktree) throw new Error(`No worktree has the branch ${pr.headRefName}`);
        goTo(worktree);
      } catch (error) {
        notify({ title: `No worktree for #${pr.number}`, body: error.message.slice(-300), level: "error" });
      }
      this.creating.delete(pr.number);
      cx.notify();
    });
  }

  // An old request, from before a restart, is dropped.
  createIfAsked(cx) {
    const request = shared(CREATE);
    if (!request) return;
    cx.timer.after(1, (cx) => {
      if (shared(CREATE)?.at !== request.at) return;
      setShared(CREATE, null);
      const pr = this.pullRequests.find(({ number }) => number === request.number);
      if (pr && Date.now() - request.at < 10_000) this.create(pr, cx);
    });
  }

  row({ pr, depth, stackedOn }, t) {
    const { level, reason } = status(pr);
    const color = { blocked: t.ansi1, waiting: t.accent, review: t.ansi4, ready: t.ansi2, unknown: t.dim }[level];
    const worktree = worktreeOf(pr, this.worktrees);
    const activeSpace = spaces().filter((space) => space.active);
    const selected = Boolean(worktree && spaceIn(worktree, activeSpace, panes()));
    const author = pr.author?.login ?? "ghost";
    const hint = [`#${pr.number} ${pr.title}`, `${author} · ${pr.isDraft ? "Draft · " : ""}${reason}${pr.autoMergeRequest ? " · Merges automatically" : ""}`, stackedOn && `Stacked on ${stackedOn}`, worktree?.replace(home(), "~")];

    return h_flex().id(`pr-${pr.number}`).h(26).flex_none().px(8).gap(7).items_center().rounded(7).cursor_pointer()
      .text_size(12).text_color(pr.isDraft && !selected ? t.dim : t.foreground)
      .when(selected, (el) => el.bg(t.selected))
      .when(!selected, (el) => el.hover((s) => s.bg(t.hover)))
      .tooltip(hint.filter(Boolean).join("\n"))
      .on_click(() => this.open(pr))
      .on_mouse_down("right", (_event, cx) => {
        cx.stop_propagation();
        this.openMenu(pr);
      })
      .when(depth > 0, (el) => el.child(div().flex_none().pl((Math.min(depth, DEEPEST_INDENT) - 1) * INDENT).text_color(t.dim).child("└")))
      .child(div().size(7).flex_none().rounded(4).bg(color))
      .child(div().flex_none().text_size(11).text_color(t.dim).child(String(pr.number)))
      .child(div().flex_1().min_w(0).truncate().child(pr.title))
      .when(author !== this.me, (el) => el.child(div().flex_none().max_w(70).truncate().text_size(11).text_color(t.dim).child(author)))
      .when(Boolean(pr.autoMergeRequest), (el) => el.child(svg("mods/pull-requests/auto-merge.svg").size(12).flex_none().text_color(t.ansi5)))
      .when(this.creating.has(pr.number), (el) => el.child(svg("mods/workspace-chrome/spinner.svg").size(12).flex_none().text_color(t.dim).spin(900)))
      .when(Boolean(worktree), (el) => el.child(svg("mods/workspace-chrome/branch.svg").size(12).flex_none().text_color(t.dim)));
  }

  header(t) {
    return h_flex().h(30).flex_none().pl(16).pr(12).gap(6).items_center().text_size(11.5).text_color(t.dim)
      .child(div().font_medium().child("Pull requests"))
      .child(div().text_size(11).child(String(this.pullRequests.length)))
      .child(div().flex_1())
      .child(div().id("refresh").px(6).py(2).rounded(5).cursor_pointer().tooltip("Refresh")
        .hover((s) => s.bg(t.hover).text_color(t.foreground))
        .on_click((_event, cx) => this.refresh(cx))
        .child(this.loading ? "…" : "↻"));
  }

  render(cx) {
    if (this.menu) return this.menu.render();
    this.createIfAsked(cx);

    const t = theme();
    const root = v_flex().id("pull-requests").size_full().min_h(0).bg(t.chrome)
      .on_size_change(({ width }, cx) => { this.width = width; cx.notify(); });
    if (this.width < NARROW) {
      return root.items_center().pt(8).text_size(11).text_color(t.dim).child(String(this.pullRequests.length));
    }
    return root
      .child(this.header(t))
      .child(v_flex().id("list").flex_1().min_h(0).px(8).pb(4).overflow_y_scrollbar()
        .when(Boolean(this.error), (el) => el.child(div().px(8).py(4).text_size(11).text_color(t.ansi1).whitespace_normal().child(this.error)))
        .when(!this.error && !this.loading && this.pullRequests.length === 0, (el) => el.child(div().px(8).py(4).text_size(12).text_color(t.dim).child("No open pull requests")))
        .children(stackRows(this.pullRequests).map((row) => this.row(row, t))));
  }
}
