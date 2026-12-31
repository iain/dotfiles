// The open pull requests I'm involved in, like GitHub's /pulls/involves page,
// linked to the worktrees that have their branches.
// Props, for the pull requests of one repository:
//   { repository: "owner/name", folder: its checkout, which can start with ~ }
// or for those of all repositories, narrowed by a GitHub search:
//   { search: "-org:name" }
// Their checkouts are found through the spaces, on every connected machine, and
// remembered for when the space is closed. To also find those that never had one:
//   { checkouts: the folder with the checkouts, machine: the one it's on, if not this one }
// New worktrees are made on that machine too, when it has the repository.
//
// A click goes to the pull request's worktree, or opens the context menu when it
// has none: only the menu leaves the app. The menu is this mod too, opened as a
// popup with { menu: true, pr, worktree }.

import { View, div, svg } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { checking, closeOverlay, exec, home, machines, notify, openOverlay, panes, props, run, setShared, shared, spaces, theme, window } from "herdr";
import { LIST_CHECKOUTS, checkoutsIn, inOrder, isBusy, isSameCheckout, openFolders, placeOf, remember, repositoryKey, searchFor, spaceIn, stackRows, status, worktreeOf, worktreesByBranch } from "./prs.js";

const PULL_REQUESTS_EVERY = 120_000, BUSY_PULL_REQUESTS_EVERY = 30_000, WORKTREES_EVERY = 15_000;
// A narrower sidebar is folded to its rail.
const NARROW = 120;
const INDENT = 12, DEEPEST_INDENT = 3;
// The popup is gone once an item is chosen, so the list makes the worktree.
const CREATE = "pull-requests.create";
const REMEMBERED = "pull-requests.checkouts";

const QUERY = `query($search: String!) {
  viewer { login }
  search(query: $search, type: ISSUE, first: 50) {
    nodes { ... on PullRequest {
      number title url isDraft mergeable reviewDecision headRefName isCrossRepository
      baseRefName baseRepository { name nameWithOwner defaultBranchRef { name } }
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

function goTo(worktree, machine) {
  const space = spaceIn(worktree, spaces(), panes(), machine);
  if (space) {
    run("space.select", { id: space.id });
  } else {
    run("space.new", { folder: worktree, machine: machine ?? "" });
  }
}

class Menu {
  constructor(cx) {
    this.selected = 0;
    this.handle = cx.focus_handle();
    this.handle.focus();
  }

  items() {
    const { pr, worktree, machine, hasCheckout } = props();
    const items = [
      ["Open on GitHub", () => openOnGitHub(pr)],
      ["Copy link", (cx) => cx.write_to_clipboard(pr.url)],
      ["Copy branch name", (cx) => cx.write_to_clipboard(pr.headRefName)],
    ];
    if (worktree) {
      items.unshift(["Go to worktree", () => goTo(worktree, machine)]);
    } else if (hasCheckout) {
      items.unshift(["Create worktree", () => setShared(CREATE, { url: pr.url, at: Date.now() })]);
    }
    return items;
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
    this.checkouts = [];
    this.creating = new Set();
    this.loading = false;
    this.error = null;
    this.checkoutsError = null;
    this.width = 0;
    if (checking()) return;

    this.refresh(cx);
    cx.timer.every(BUSY_PULL_REQUESTS_EVERY, (cx) => { if (window()?.visible && this.isStale()) this.refresh(cx); });
    cx.timer.every(WORKTREES_EVERY, (cx) => { if (window()?.visible) this.refreshWorktrees(cx); });
  }

  placeOf(pr) {
    const hasSpace = (worktree, machine) => Boolean(spaceIn(worktree, spaces(), panes(), machine));
    return placeOf(pr, this.checkouts, hasSpace, props().machine);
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
        const response = await output("gh", ["api", "graphql", "-f", `search=${searchFor(props())}`, "-f", `query=${QUERY}`], { timeout: 30_000 });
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
      await this.readWorktrees();
      cx.notify();
    });
  }

  async readWorktrees() {
    try {
      if (props().repository) {
        await this.readCheckout();
      } else {
        await this.findCheckouts();
      }
      this.checkoutsError = null;
    } catch (error) {
      this.checkoutsError = error.message;
    }
  }

  async readCheckout() {
    const repository = repositoryKey(props().repository);
    const folder = props().folder.replace(/^~/, home());
    const worktrees = worktreesByBranch(await output("git", ["worktree", "list", "--porcelain"], { cwd: folder }));
    this.checkouts = [{ repository, machine: null, folder, worktrees }];
  }

  // One machine that fails doesn't hide the checkouts of the others.
  async findCheckouts() {
    const others = machines().filter(({ name, layout }) => name && layout === "ready").map(({ name }) => name);
    const toRead = [null, ...others];
    const before = shared(REMEMBERED) ?? [];
    const results = await Promise.allSettled(toRead.map((machine) => this.checkoutsOn(machine, before)));

    const found = results.flatMap((result) => result.value ?? []);
    const wereRead = toRead.filter((_machine, index) => results[index].status === "fulfilled");
    const remembered = remember(before, found, wereRead);
    if (JSON.stringify(remembered) !== JSON.stringify(before)) setShared(REMEMBERED, remembered);
    this.checkouts = inOrder(found, remembered);

    const failed = results.find(({ status }) => status === "rejected");
    if (failed) throw failed.reason;
  }

  async checkoutsOn(machine, remembered) {
    const { checkouts, machine: checkoutsMachine } = props();
    const parent = checkouts && machine === (checkoutsMachine ?? null) ? checkouts : "";
    const open = openFolders(machine, spaces(), panes());
    const closed = remembered.filter((checkout) => checkout.machine === machine).map(({ folder }) => folder);
    try {
      const list = await output("sh", ["-c", LIST_CHECKOUTS, "sh", parent, ...open, ...closed], { on: machine, timeout: 10_000 });
      return checkoutsIn(list, machine, open);
    } catch (error) {
      throw new Error(`Worktrees on ${machine ?? "this computer"}: ${error.message}`);
    }
  }

  open(pr) {
    const place = this.placeOf(pr);
    if (place?.worktree) {
      goTo(place.worktree, place.checkout.machine);
    } else {
      this.openMenu(pr);
    }
  }

  openMenu(pr) {
    const place = this.placeOf(pr);
    const height = place ? 136 : 105;
    openOverlay({ mod: "pull-requests", kind: "popup", width: 190, height, props: { menu: true, pr, worktree: place?.worktree, machine: place?.checkout.machine, hasCheckout: Boolean(place) } });
  }

  // A fork's branch can have the name of an unrelated local one, so it gets a
  // pr-<number> branch from bin/worktree. Both ways run wt's hooks.
  create(pr, cx) {
    const checkout = this.placeOf(pr)?.checkout;
    if (!checkout || this.creating.has(pr.url)) return;
    this.creating.add(pr.url);
    cx.notify();
    cx.spawn(async (cx) => {
      const options = { cwd: checkout.folder, on: checkout.machine, timeout: 600_000 };
      try {
        if (pr.isCrossRepository) {
          await output("worktree", ["pr", String(pr.number)], options);
        } else {
          await output("wt", ["switch", `pr:${pr.number}`, "--no-cd", "--yes"], options);
        }
        await this.readWorktrees();
        const updated = this.checkouts.find((other) => isSameCheckout(checkout, other));
        const worktree = updated && worktreeOf(pr, updated.worktrees);
        if (!worktree) throw new Error(`No worktree has the branch ${pr.headRefName}`);
        goTo(worktree, checkout.machine);
      } catch (error) {
        notify({ title: `No worktree for #${pr.number}`, body: error.message.slice(-300), level: "error" });
      }
      this.creating.delete(pr.url);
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
      const pr = this.pullRequests.find(({ url }) => url === request.url);
      if (pr && Date.now() - request.at < 10_000) this.create(pr, cx);
    });
  }

  row({ pr, depth, stackedOn }, t) {
    const { level, reason } = status(pr);
    const color = { blocked: t.ansi1, waiting: t.accent, review: t.ansi4, ready: t.ansi2, unknown: t.dim }[level];
    const place = this.placeOf(pr);
    const worktree = place?.worktree;
    const machine = place?.checkout.machine;
    const activeSpace = spaces().filter((space) => space.active);
    const selected = Boolean(worktree && spaceIn(worktree, activeSpace, panes(), machine));
    const author = pr.author?.login ?? "ghost";
    const { name, nameWithOwner } = pr.baseRepository;
    const label = props().repository ? String(pr.number) : name;
    const hint = [`${props().repository ? "" : nameWithOwner}#${pr.number} ${pr.title}`, `${author} · ${pr.isDraft ? "Draft · " : ""}${reason}${pr.autoMergeRequest ? " · Merges automatically" : ""}`, stackedOn && `Stacked on ${stackedOn}`, worktree && [machine, worktree.replace(home(), "~")].filter(Boolean).join(": ")];

    return h_flex().id(pr.url).h(26).flex_none().px(8).gap(7).items_center().rounded(7).cursor_pointer()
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
      .child(div().flex_none().max_w(80).truncate().text_size(11).text_color(t.dim).child(label))
      .child(div().flex_1().min_w(0).truncate().child(pr.title))
      .when(author !== this.me, (el) => el.child(div().flex_none().max_w(70).truncate().text_size(11).text_color(t.dim).child(author)))
      .when(Boolean(pr.autoMergeRequest), (el) => el.child(svg("mods/pull-requests/auto-merge.svg").size(12).flex_none().text_color(t.ansi5)))
      .when(this.creating.has(pr.url), (el) => el.child(svg("mods/workspace-chrome/spinner.svg").size(12).flex_none().text_color(t.dim).spin(900)))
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
        .children([this.error, this.checkoutsError].filter(Boolean).map((error) =>
          div().px(8).py(4).text_size(11).text_color(t.ansi1).whitespace_normal().child(error)))
        .when(!this.error && !this.loading && this.pullRequests.length === 0, (el) => el.child(div().px(8).py(4).text_size(12).text_color(t.dim).child("No open pull requests")))
        .children(stackRows(this.pullRequests).map((row) => this.row(row, t))));
  }
}
