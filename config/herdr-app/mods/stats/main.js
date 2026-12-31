// One row with this Mac's CPU and memory, and how much of Claude's 5-hour and
// 7-day limits is used. Hovering over one says more.
// It has no props, and fits a sidebar block 34 px high.
// The icons are Lucide's (ISC license).

import { View, div, svg } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { checking, exec, theme, window } from "herdr";
import { SAMPLE, meters } from "./stats.js";

const EVERY = 5_000;
// A narrower sidebar is folded to its rail.
const NARROW = 120;
const ICONS = { cpu: "mods/stats/cpu.svg", memory: "mods/stats/memory.svg" };

export default class Stats extends View {
  init(_props, cx) {
    this.sample = "";
    this.sampling = false;
    this.width = 0;
    if (checking()) return;

    this.refresh(cx);
    cx.timer.every(EVERY, (cx) => { if (window()?.visible) this.refresh(cx); });
  }

  // A failed one keeps the last numbers, as the next one is soon.
  refresh(cx) {
    if (this.sampling) return;
    this.sampling = true;
    cx.spawn(async (cx) => {
      try {
        this.sample = (await exec("sh", ["-c", SAMPLE], { timeout: 10_000 })).stdout;
      } catch (error) {
        console.log(`stats: ${error.message}`);
      }
      this.sampling = false;
      cx.notify();
    });
  }

  meter({ name, percent, level, hint, old }, t) {
    const color = { normal: t.muted, high: t.accent, full: t.ansi1 }[level];
    const icon = ICONS[name] ? svg(ICONS[name]).size(12).flex_none().text_color(t.dim) : div().flex_none().text_color(t.dim).child(name);
    return v_flex().id(name).flex_1().min_w(0).gap(4).tooltip(hint).when(old, (el) => el.opacity(0.5))
      .child(h_flex().h(14).gap(5).items_center().child(icon).child(div().text_color(color).child(`${percent}%`)))
      .child(div().w_full().h(2).rounded(1).bg(t.border)
        .child(div().h_full().rounded(1).bg(color).w(`${percent}%`)));
  }

  render() {
    const t = theme();
    const root = h_flex().id("stats").size_full().px(16).gap(12).items_center().bg(t.chrome).text_size(11)
      .on_size_change(({ width }, cx) => { this.width = width; cx.notify(); });
    if (this.width < NARROW) return root;

    return root.children(meters(this.sample, Date.now() / 1000).map((meter) => this.meter(meter, t)));
  }
}
