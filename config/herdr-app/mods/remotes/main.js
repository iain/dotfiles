// A dialog that disconnects the machines herdr shows, and connects them again.
// Disconnecting is `hc machine rm`: its spaces and agents leave the app, and keep
// running over there. herdr then forgets the machine, so this remembers it.

import { View, div } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { checking, closeOverlay, exec, props, setShared, shared, theme } from "herdr";
import { isDisconnected, list, toggle } from "./remotes.js";

const SAVED = "remotes.disconnected";

// hc prints an error as JSON.
function messageOf(result) {
  const text = (result.stderr || result.stdout).trim();
  try {
    const { message, hint } = JSON.parse(text).error;
    return hint ? `${message} (${hint})` : message;
  } catch {
    return text || "hc failed";
  }
}

async function hc(...args) {
  const result = await exec("hc", args, { timeout: 60_000 });
  if (result.code !== 0) throw new Error(messageOf(result));
  return result.stdout;
}

const io = { hc, load: () => shared(SAVED) ?? [], save: (machines) => setShared(SAVED, machines) };

export default class Remotes extends View {
  init(_props, cx) {
    this.remotes = null;
    this.selected = 0;
    this.busy = null;
    this.error = null;
    this.handle = cx.focus_handle();
    this.handle.focus();
    if (checking()) return;

    cx.spawn(async (cx) => {
      try {
        this.remotes = list(JSON.parse(await hc("machine", "ls")).machines, io.load());
      } catch (error) {
        this.error = error.message;
      }
      cx.notify();
    });
  }

  close() {
    closeOverlay(props().overlay);
  }

  choose(index, cx) {
    const remote = this.remotes?.[index];
    if (!remote || this.busy) return;
    this.busy = remote.name;
    this.error = null;
    cx.notify();
    cx.spawn(async (cx) => {
      try {
        await toggle(remote, io);
        this.close();
      } catch (error) {
        this.error = error.message;
      }
      this.busy = null;
      cx.notify();
    });
  }

  key(event, cx) {
    const count = this.remotes?.length || 1;
    if (event.key === "down") this.selected = (this.selected + 1) % count;
    else if (event.key === "up") this.selected = (this.selected + count - 1) % count;
    else if (event.key === "enter") this.choose(this.selected, cx);
    else if (event.key === "escape") this.close();
    else return;
    cx.stop_propagation();
    cx.notify();
  }

  row(remote, index, t) {
    const off = isDisconnected(remote);
    const action = off ? "Connect" : "Disconnect";
    return h_flex().id(`remote-${remote.name}`).h(36).flex_none().px(10).gap(8).items_center().rounded(7).cursor_pointer()
      .when(index === this.selected, (el) => el.bg(t.selected))
      .hover((s) => s.bg(t.hover))
      .on_click((_event, cx) => this.choose(index, cx))
      .child(div().size(7).flex_none().rounded(4).bg(remote.state === "connected" ? t.ansi2 : t.dim))
      .child(div().flex_none().text_color(off ? t.dim : t.foreground).child(remote.name))
      .child(div().flex_1().min_w(0).truncate().text_size(11).text_color(t.dim).child(remote.state))
      .child(div().flex_none().text_size(11.5).text_color(t.muted).child(this.busy === remote.name ? "…" : action));
  }

  render() {
    const t = theme();
    return v_flex().id("remotes").track_focus(this.handle).size_full().p(12).gap(4).bg(t.popover).text_size(12.8).text_color(t.foreground)
      .on_key_down((event, cx) => this.key(event, cx))
      .child(div().px(10).pb(4).font_medium().child("Machines"))
      .child(v_flex().id("list").flex_1().min_h(0).overflow_y_scrollbar()
        .children((this.remotes ?? []).map((remote, index) => this.row(remote, index, t)))
        .when(this.remotes?.length === 0, (el) => el.child(div().px(10).text_color(t.dim).child("No other machines"))))
      .when(Boolean(this.error), (el) => el.child(div().px(10).text_size(11).text_color(t.ansi1).whitespace_normal().child(this.error)))
      .child(div().px(10).text_size(11).text_color(t.dim).child("A disconnected machine's agents keep running"));
  }
}
