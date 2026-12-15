const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const M = require('../home/WorkspaceModel.js');

const root = path.resolve(__dirname, '..');
// Snapshots come from the real normalizer, so these checks also pin the Python -> JS contract.
const cache = {};
function snap(name) {
  if (!cache[name]) cache[name] = JSON.parse(execFileSync('python3', ['-B', path.join(root, 'workspaces.py'), '--snapshot',
    '--fixture', path.join(root, 'tests/fixtures/hypr', name + '.json')], {encoding: 'utf8'}));
  return cache[name];
}
const near = (a, b, eps = 1e-3) => assert.ok(Math.abs(a - b) <= eps, `${a} ≈ ${b}`);
const byAddress = (rows, address) => rows.find(row => row.address === address);

// ---------------------------------------------------------------- exports
for (const name of ['logicalSize', 'lanes', 'laneLayout', 'project', 'columns', 'windowRows', 'tabs', 'tabWidth', 'nextFreeSlot',
  'slotTarget', 'stepSelection', 'layoutStep', 'normalizeLabel', 'normalizeLabels', 'migrateLabel', 'globalKey', 'consoleKey',
  'modeGlyph', 'statusChip', 'contrast']) assert.equal(typeof M[name], 'function', name);

// ---------------------------------------------------------------- B9: scrolling geometry
{
  const s = snap('scrolling-offscreen'), monitor = s.monitors[0];
  const list = M.windowsOn(s, 1);
  const layout = M.columns(list, monitor);
  assert.equal(layout.count, 5);
  assert.deepEqual(layout.columns.map(c => c.visibility), ['offscreen', 'clipped', 'full', 'clipped', 'offscreen']);
  assert.deepEqual(layout.columns.map(c => c.windows), [['0xc1'], ['0xc2'], ['0xc3', '0xc4'], ['0xc5'], ['0xc6']]);
  assert.deepEqual([layout.left, layout.right], [1, 1]);
  // Strip rail: columns span -1800..4230; the viewport is the monitor's 0..2560.
  near(layout.strip.segments[0].start, 0);
  near(layout.strip.segments[0].end, 1200 / 6030);
  near(layout.strip.segments[4].end, 1);
  near(layout.strip.viewport.start, 1800 / 6030);
  near(layout.strip.viewport.end, 4360 / 6030);
  assert.equal(layout.strip.scrolls, true);
  assert.deepEqual(layout.strip.segments.map(seg => seg.index), [1, 2, 3, 4, 5]);

  const stage = {width: 1280, height: 540};
  const clippedLeft = M.project(byAddress(list, '0xc2'), monitor, stage);
  assert.deepEqual(clippedLeft, {x: 0, y: 18.5, width: 300, height: 518.5, clipped: true, offscreen: false, side: 'left',
    frame: {x: -300, y: 0, width: 600, height: 518.5}, visible: 0.5, clipLeft: true, clipRight: false, fullscreen: false, maximized: false});
  const clippedRight = M.project(byAddress(list, '0xc5'), monitor, stage);
  assert.equal(clippedRight.side, 'right');
  assert.deepEqual([clippedRight.frame.x, clippedRight.frame.width], [0, 600]);
  assert.equal(clippedRight.clipRight, true);
  near(clippedRight.x + clippedRight.width, 1280);
  near(clippedRight.visible, 740 / 1200);
  const full = M.project(byAddress(list, '0xc3'), monitor, stage);
  assert.deepEqual([full.x, full.width, full.clipped, full.offscreen, full.side, full.visible], [305, 600, false, false, '', 1]);
  for (const [address, side] of [['0xc1', 'left'], ['0xc6', 'right']]) {
    const p = M.project(byAddress(list, address), monitor, stage);
    assert.deepEqual([p.offscreen, p.clipped, p.side, p.width, p.height, p.visible], [true, false, side, 0, 0, 0]);
  }
  // Monitor origins are respected (HDMI above eDP-1 at y = 1080).
  const dual = snap('dual-stacked'), edp = dual.monitors[1];
  const discord = M.project(dual.windows.find(w => w.address === '0x5615d0aa0010'), edp, {width: 768, height: 480});
  assert.deepEqual([discord.x, discord.y, discord.clipped], [3, 18.5, false]);
  // A single-column workspace does not scroll.
  assert.equal(M.columns(M.windowsOn(snap('single'), 1), snap('single').monitors[0]).strip.scrolls, false);
  assert.deepEqual(M.columns([], null), {columns: [], count: 0, left: 0, right: 0,
    strip: {segments: [], viewport: {start: 0, end: 1}, scrolls: false}});
}
// Fullscreen, maximized and groups
{
  const s = snap('states'), monitor = s.monitors[0], list = M.windowsOn(s, 1), stage = {width: 960, height: 540};
  const game = M.project(byAddress(list, '0xe2'), monitor, stage);
  assert.deepEqual([game.x, game.y, game.width, game.height, game.fullscreen, game.maximized], [0, 0, 960, 540, true, false]);
  const browser = M.project(byAddress(list, '0xe3'), monitor, stage);
  assert.deepEqual([browser.x, browser.y, browser.width, browser.height, browser.maximized], [0, 15.5, 960, 524.5, true]);
  const layout = M.columns(list, monitor);
  assert.deepEqual(layout.columns.map(c => c.windows), [['0xe3', '0xe4']]);  // floating, fullscreen, hidden excluded
  const rows = M.windowRows(s, 'workspace', 1);
  assert.deepEqual(rows.map(row => [row.address, row.chips]), [
    ['0xe2', ['full']], ['0xe3', ['max']], ['0xe4', ['tiled', 'group 1/3']], ['0xe5', ['tiled', 'group 2/3']],
    ['0xe6', ['tiled', 'group 3/3']], ['0xe1', ['float']]]);
  assert.equal(byAddress(rows, '0xe2').focused, true);
  assert.equal(byAddress(rows, '0xe6').title, 'group three');
}
// Inspector rows and chips on a scrolling workspace
{
  const s = snap('scrolling-offscreen');
  const rows = M.windowRows(s, 'workspace', 1);
  assert.deepEqual(rows.map(row => [row.address, row.chips]), [
    ['0xc1', ['col 1/5', 'offscreen']], ['0xc2', ['col 2/5', 'clipped']], ['0xc3', ['col 3 · 1/2']], ['0xc4', ['col 3 · 2/2']],
    ['0xc7', ['float']], ['0xc5', ['col 4/5', 'clipped']], ['0xc6', ['col 5/5', 'offscreen']]]);
  assert.equal(byAddress(rows, '0xc3').column, 3);
  assert.deepEqual(M.statusChip({fullscreen: 0, floating: false, group: []}, {mode: 'dwindle'}), ['tiled']);
  assert.deepEqual(M.statusChip({address: '0x2', fullscreen: 0, floating: true, group: ['0x1', '0x2']}, {visibility: 'offscreen'}),
    ['float', 'group 2/2', 'offscreen']);
  assert.deepEqual(M.statusChip({fullscreen: 3, floating: true}), ['full']);
  // Maximized (fullscreen 1) says MAX, floating or not; a one-member group gets no group chip.
  assert.deepEqual(M.statusChip({fullscreen: 1, floating: false, group: []}, {mode: 'dwindle'}), ['max']);
  assert.deepEqual(M.statusChip({fullscreen: 1, floating: true, group: []}), ['max']);
  assert.deepEqual(M.statusChip({address: '0xe3', fullscreen: 1, group: ['0xe3']}, {mode: 'dwindle'}), ['max']);
  assert.deepEqual(byAddress(M.windowRows(snap('states'), 'workspace', 1), '0xe3').group, ['0xe3']);
  const all = M.windowRows(snap('dual-stacked'), 'all');
  // "All" reads strictly by displayed number across monitors (ties by id): 1, 1, 2, 2.
  assert.deepEqual(all.map(row => row.workspace), [1, 11, 11, 11, 2, 12, 12]);
  assert.deepEqual(all.map(row => row.number), ['1', '1', '1', '1', '2', '2', '2']);
  assert.deepEqual(all.filter(row => row.workspace === 11).map(row => row.chips[0]), ['col 1/3', 'col 2/3', 'col 3/3']);
  assert.deepEqual(byAddress(all, '0x5615d0236990').chips, ['col 3/3', 'offscreen']);  // x = 2566 on a 2560 monitor
  assert.deepEqual(M.windowRows(snap('specials'), 'all').map(row => row.address), ['0xf1']);  // specials have their own panel
  assert.deepEqual(M.windowRows({ok: false}, 'all'), []);
  assert.deepEqual(M.windowRows(snap('single'), 'workspace', 99), []);
}

// ---------------------------------------------------------------- B10: lanes and lane layout
{
  const dual = snap('dual-stacked');
  const lanes = M.lanes(dual, 'eDP-1', {'11': 'code', '1': 'chat'});
  assert.deepEqual(lanes.map(l => [l.name, l.here, l.focused, l.block, l.resolution, l.mode, l.chip, l.activeWorkspace, l.nextSlot]), [
    ['HDMI-A-1', false, true, 1, '2560×1080', 'scrolling', 'Scrolling', 11, 3],
    ['eDP-1', true, false, 0, '1536×960', 'dwindle', 'Tiling', 1, 3]]);
  assert.deepEqual(lanes[0].tabs.map(t => [t.id, t.number, t.label, t.meta, t.active, t.focused]), [
    [11, '1', 'code', '󰝥 3', true, true], [12, '2', '', '󱓻 2', false, false]]);
  assert.deepEqual(lanes[1].tabs.map(t => t.meta), ['󱓻 1', '󰔶 1']);
  assert.deepEqual(M.lanes({ok: false, monitors: [{name: 'x'}]}, ''), []);
  const triple = M.lanes(snap('triple'), 'DP-1');
  assert.deepEqual(triple[0].tabs.map(t => [t.id, t.number, t.guest]), [[11, '1', false], [5, '5', true]]);
  const named = M.tabs(snap('degenerate'), 'eDP-1', {});
  assert.deepEqual(named.map(t => [t.id, t.number, t.label, t.named]), [[1, '1', '', false], [-1337, '', 'music', true]]);
  assert.equal(M.lanes(snap('specials'), 'HDMI-A-1')[0].special, 'qconsole');
}
{
  const monitors = [{width: 2560, height: 1080}, {width: 1920, height: 1080}, {width: 1080, height: 1920}, {width: 1536, height: 960}];
  // The desk box Home allocates to the lanes (inspect().home.workspaces.desk from
  // offscreen renders), per screen size and monitor count: the lower band gives
  // back room so one stage keeps >= 96 px (plus the compact strip). The 1366×768
  // heights follow deskMinimum with a shorter filmstrip in focus mode. Re-measure
  // them with the offscreen render when the lower band changes.
  const desks = {
    '2560x1080': [[1072, 272], [1072, 272], [1072, 272], [1072, 272]],
    '1920x1080': [[791, 272], [791, 272], [791, 272], [791, 272]],
    '1366x768': [[552, 198], [552, 216], [552, 216], [552, 216]]};
  const expected = {'2560x1080': ['single', 'row', 'focus', 'focus'], '1920x1080': ['single', 'row', 'focus', 'focus'],
    '1366x768': ['single', 'focus', 'focus', 'focus']};
  for (const [screen, boxes] of Object.entries(desks)) {
    for (let count = 1; count <= 4; count++) {
      const [W, H] = boxes[count - 1];
      // The console reserves exactly this minimum for the desk.
      assert.ok(H >= M.deskMinimum(count), `${screen} ×${count}: desk ${H}px < minimum ${M.deskMinimum(count)}`);
      for (let selected = 0; selected < count; selected++) {
        const layout = M.laneLayout(monitors.slice(0, count), W, H, selected);
        const label = `${screen} ×${count} sel ${selected}`;
        assert.equal(layout.mode, expected[screen][count - 1], label);
        assert.equal(layout.lanes.length, count, label);
        assert.deepEqual(layout.lanes.map(l => l.index), [...Array(count).keys()], label);
        for (const lane of layout.lanes) {
          assert.ok(lane.x >= 0 && lane.y >= 0 && lane.x + lane.width <= W && lane.y + lane.height <= H, `${label}: lane ${lane.index} inside`);
          if (lane.compact) {
            // Collapsed lanes are one slim chip strip, not header + tab row.
            assert.equal(lane.height, M.LANE.compact, `${label}: compact strip height`);
            assert.ok(lane.height >= 28 && lane.height <= 32);
            assert.deepEqual(lane.tabs, {y: 0, height: M.LANE.compact, width: lane.width});
            assert.equal(lane.stage.height, 0);
            assert.ok(lane.width >= 150, `${label}: compact lane ${lane.width}px`);
          } else {
            const m = monitors[lane.index];
            assert.ok(lane.tabs.height === (H === 216 ? M.LANE.shortTabs : M.LANE.tabs) && lane.tabs.y + lane.tabs.height === lane.height, `${label}: tabs at bottom`);
            assert.ok(lane.stage.height >= M.LANE.minStage, `${label}: stage ${lane.stage.height}px tall`);
            assert.ok(lane.stage.x >= 0 && lane.stage.x + lane.stage.width <= lane.width, `${label}: stage inside lane`);
            assert.ok(lane.stage.y >= M.LANE.header && lane.stage.y + lane.stage.height <= lane.tabs.y, `${label}: stage between header and tabs`);
            near(lane.stage.width / lane.stage.height, m.width / m.height, 0.05);
          }
        }
        for (let a = 0; a < count; a++) for (let b = a + 1; b < count; b++) {
          const p = layout.lanes[a], q = layout.lanes[b];
          assert.ok(p.x + p.width <= q.x || q.x + q.width <= p.x || p.y + p.height <= q.y || q.y + q.height <= p.y, `${label}: ${a}/${b} overlap`);
        }
        if (layout.mode === 'focus') {
          assert.equal(layout.lanes.filter(l => !l.compact).length, 1);
          assert.equal(layout.lanes[selected].compact, false);
          assert.equal(layout.selected, selected);
        }
      }
    }
  }
  // The rendered 1366×768 dual-monitor stage (2560×1080 HDMI selected) measured 227×96.
  const dual1366 = M.laneLayout(monitors.slice(0, 2), 552, 216, 0).lanes[0].stage;
  assert.ok(dual1366.height >= 96 && Math.abs(dual1366.width - 227) <= 2, JSON.stringify(dual1366));
  // On large screens (e.g. 2560×1440 desk 1072×615), lanes hug their width-limited
  // stages tightly instead of leaving vertical dead space above and below.
  const dual169 = M.laneLayout([{width: 2560, height: 1440}, {width: 1920, height: 1080}], 1072, 615, 0);
  assert.equal(dual169.mode, 'row');
  assert.ok(dual169.height < 420, `dual 16:9 hugs vertically: ${dual169.height}`);
  for (const lane of dual169.lanes) {
    assert.equal(lane.height, dual169.height);
    assert.equal(lane.stage.y, M.LANE.header + 2);
    assert.ok(lane.tabs.y - (lane.stage.y + lane.stage.height) <= 1);
    assert.equal(lane.stage.x, 8);
  }
  // Mixed aspect ratios on a tall screen balance lane widths so both stages match height with zero dead space.
  const dualMixed = M.laneLayout([{width: 2560, height: 1080}, {width: 1536, height: 960}], 1072, 615, 0);
  assert.equal(dualMixed.mode, 'row');
  assert.ok(dualMixed.height < 400, `dual mixed hugs vertically: ${dualMixed.height}`);
  assert.ok(Math.abs(dualMixed.lanes[0].stage.height - dualMixed.lanes[1].stage.height) <= 2);
  for (const lane of dualMixed.lanes) {
    assert.equal(lane.stage.y, M.LANE.header + 2);
    assert.ok(lane.tabs.y - (lane.stage.y + lane.stage.height) <= 1);
  }
  // Single ultrawide, focus mode with ultrawide selected, and tall stacked lanes all hug vertically.
  const singleWide = M.laneLayout([{width: 2560, height: 1080}], 1072, 615, 0);
  assert.equal(singleWide.mode, 'single');
  assert.ok(singleWide.height < 580 && singleWide.lanes[0].stage.y === M.LANE.header + 2);
  const focusWide = M.laneLayout(monitors.slice(0, 3), 1072, 615, 0);
  assert.equal(focusWide.mode, 'focus');
  assert.ok(focusWide.height < 615);
  assert.equal(focusWide.lanes[1].y, focusWide.lanes[0].height + M.LANE.compactGap);
  const tallStack = M.laneLayout([{width: 2560, height: 1440}, {width: 1920, height: 1080}], 820, 1200, 0);
  assert.equal(tallStack.mode, 'stack');
  assert.ok(tallStack.height < 1200);
  assert.equal(tallStack.lanes[1].y, tallStack.lanes[0].height + M.LANE.gap);
  assert.equal(M.laneLayout(monitors.slice(0, 2), 820, 800, 0).mode, 'stack');  // tall boxes stack two lanes
  assert.deepEqual(M.laneLayout([], 800, 300), {mode: 'empty', lanes: [], width: 800, height: 300});
  assert.equal(M.laneLayout(monitors.slice(0, 3), 800, 300, 9).selected, 2);  // clamped
  assert.deepEqual(M.logicalSize(2880, 1800, 1.5, 0), {width: 1920, height: 1200});
  assert.deepEqual(M.logicalSize(3840, 2160, 2, 1), {width: 1080, height: 1920});
  assert.deepEqual(M.logicalSize(1920, 1080, 0, 0), {width: 1920, height: 1080});
}

// ---------------------------------------------------------------- B11: tab widths and meta
{
  assert.deepEqual(M.tabWidth(2, 405), {width: 120, overflow: false, total: 284});
  const tight = M.tabWidth(10, 405);
  assert.deepEqual([tight.width, tight.overflow], [M.TAB.min, true]);
  assert.equal(M.tabWidth(1, 2000).width, M.TAB.max);
  assert.deepEqual(M.tabWidth(0, 400), {width: 0, overflow: false, total: M.TAB.plus});
  assert.equal(M.tabWidth(3, 300, false).width, 96);
  // At 1920×1080 (row lanes ~405px) up to 3 tabs keep a 92px+ width and never overflow.
  for (let n = 1; n <= 3; n++) assert.equal(M.tabWidth(n, 405).overflow, false, `${n} tabs`);
  assert.deepEqual(['dwindle', 'scrolling', 'floating', 'bogus'].map(M.modeGlyph), ['󱓻', '󰝥', '󰔶', '󱓻']);
  // Long captions grow the tab without sacrificing its thumbnail.
  assert.deepEqual(M.tabSize(92, 140), {width: 140, fits: true});
  assert.deepEqual(M.tabSize(120, 60), {width: 120, fits: true});
  assert.deepEqual(M.tabSize(92, 215), {width: 215, fits: true});  // 16 wide CJK chars
  assert.deepEqual(M.tabSize(92, 400), {width: M.TAB.fit, fits: false});
  assert.equal(M.tabSize(0, 30).width, M.TAB.min);
  const meta = M.tabs(snap('scrolling-offscreen'), 'HDMI-A-1')[0].meta;
  assert.equal(meta, '󰝥 7');
  assert.ok(!/win|scrolling|·/.test(meta), 'meta is glyph + count only');
}

// ---------------------------------------------------------------- slots and selection
{
  const dual = snap('dual-stacked');
  assert.equal(M.nextFreeSlot(dual, 'HDMI-A-1'), 3);
  assert.equal(M.nextFreeSlot(dual, 'nope'), 0);
  const full = JSON.parse(JSON.stringify(dual));
  for (let slot = 1; slot <= 10; slot++) full.workspaces.push({id: 10 + slot, monitor: 'HDMI-A-1'});
  assert.equal(M.nextFreeSlot(full, 'HDMI-A-1'), 0);
  assert.deepEqual(M.slotTarget(dual, 'eDP-1', 2), {id: 2, slot: 2, monitor: 'eDP-1', exists: true, shownOn: 'eDP-1', elsewhere: false});
  assert.deepEqual(M.slotTarget(dual, 'HDMI-A-1', 10), {id: 20, slot: 10, monitor: 'HDMI-A-1', exists: false, shownOn: 'HDMI-A-1', elsewhere: false});
  assert.deepEqual(M.slotTarget(snap('triple'), 'eDP-1', 5), {id: 5, slot: 5, monitor: 'eDP-1', exists: true, shownOn: 'DP-1', elsewhere: true});
  for (const bad of [0, 11, 'x', null]) assert.equal(M.slotTarget(dual, 'eDP-1', bad), null);
  const keys = ['a', 'b', 'c'];
  assert.equal(M.stepSelection(keys, 'b', 1), 'c');
  assert.equal(M.stepSelection(keys, 'c', 1), 'c');
  assert.equal(M.stepSelection(keys, 'a', -1), 'a');
  assert.equal(M.stepSelection(keys, 'b', -5), 'a');
  assert.equal(M.stepSelection(keys, 'gone', 1), 'a');
  assert.equal(M.stepSelection(keys, 'gone', -1), 'c');
  assert.equal(M.stepSelection([], 'a', 1), null);
  assert.equal(M.stepSelection(null, 'a', 1), null);
}

// ---------------------------------------------------------------- B12: key mapping
{
  const {Key, Mod} = M;
  const ev = (key, modifiers = 0, nativeScanCode = 0, text = '') => ({key, modifiers, nativeScanCode, text});
  // Global Alt+digit by scan code (layout independent; Shift+1 is "!" on US, "1" on AZERTY).
  for (let code = 10; code <= 19; code++) {
    assert.deepEqual(M.globalKey(ev(0, Mod.Alt, code)), {action: 'switch', slot: code - 9});
    assert.deepEqual(M.globalKey(ev(0, Mod.Alt | Mod.Shift, code)), {action: 'send', slot: code - 9});
  }
  for (const [mods, code] of [[0, 10], [Mod.Alt, 9], [Mod.Alt, 20], [Mod.Alt | Mod.Control, 10], [Mod.Alt | Mod.Meta, 12]])
    assert.equal(M.globalKey(ev(0x31, mods, code)), null);

  // Home dispatches Alt+digit directly whatever has focus; while renaming it is ignored.
  assert.deepEqual(M.homeKey(ev(0x32, Mod.Alt, 11), {renaming: false}), {action: 'switch', slot: 2});
  assert.deepEqual(M.homeKey(ev(0x32, Mod.Alt | Mod.Shift, 11), {}), {action: 'send', slot: 2});
  assert.deepEqual(M.homeKey(ev(0x32, Mod.Alt, 11)), {action: 'switch', slot: 2});
  assert.equal(M.homeKey(ev(0x32, Mod.Alt, 11), {renaming: true}), null);
  assert.equal(M.homeKey(ev(0x32, Mod.Alt | Mod.Shift, 11), {renaming: true}), null);
  assert.equal(M.homeKey(ev(0x32, 0, 11, '2'), {}), null);
  // consoleKey alone drops Alt+digit outside the console: that is why Home must not route through it.
  assert.equal(M.consoleKey(ev(0x32, Mod.Alt, 11), {inConsole: false}), null);

  const outside = {inConsole: false};
  assert.deepEqual(M.consoleKey(ev(Key.Tab), outside), {action: 'enter'});
  assert.deepEqual(M.consoleKey(ev(Key.Down), outside), {action: 'enter'});
  assert.equal(M.consoleKey(ev(Key.Backtab, Mod.Shift), outside), null);
  assert.equal(M.consoleKey(ev(Key.T, 0, 28, 't'), outside), null);
  assert.deepEqual(M.consoleKey(ev(Key.Escape), outside), {action: 'escape'});

  const inside = {inConsole: true};
  const table = [
    [ev(Key.Backtab, Mod.Shift), {action: 'leave'}], [ev(Key.Tab, Mod.Shift), {action: 'leave'}],
    [ev(Key.Up), {action: 'prevWindow'}], [ev(Key.Down), {action: 'nextWindow'}],
    [ev(Key.Left), {action: 'prevTab'}], [ev(Key.Right), {action: 'nextTab'}],
    [ev(Key.Return), {action: 'go'}], [ev(Key.Enter), {action: 'go'}], [ev(Key.Space, 0, 65, ' '), {action: 'act'}],
    [ev(Key.T, 0, 28, 't'), {action: 'toggleFloating'}], [ev(Key.F, 0, 41, 'f'), {action: 'toggleFullscreen'}],
    [ev(Key.P, 0, 33, 'p'), {action: 'togglePin'}], [ev(Key.G, 0, 42, 'g'), {action: 'toggleGroup'}],
    [ev(Key.S, 0, 39, 's'), {action: 'sendScratch'}], [ev(Key.L, 0, 46, 'l'), {action: 'layout', back: false}],
    [ev(Key.L, Mod.Shift, 46, 'L'), {action: 'layout', back: true}], [ev(Key.N, 0, 57, 'n'), {action: 'newWorkspace'}],
    [ev(Key.R, 0, 27, 'r'), {action: 'rename'}], [ev(Key.F2, 0, 68), {action: 'rename'}], [ev(Key.W, 0, 25, 'w'), {action: 'scope'}],
    [ev(Key.Delete, 0, 119), {action: 'armClose'}], [ev(Key.BracketLeft, 0, 34, '['), {action: 'panLeft'}],
    [ev(Key.BracketRight, 0, 35, ']'), {action: 'panRight'}],
  ];
  for (const [event, action] of table) assert.deepEqual(M.consoleKey(event, inside), action, JSON.stringify(event));
  assert.deepEqual(M.consoleKey(ev(Key.Up), {inConsole: true, atTop: true}), {action: 'leave'});
  assert.deepEqual(M.consoleKey(ev(Key.Delete), {inConsole: true, armedClose: true}), {action: 'close'});
  // Digit row by scan code: plain -> slot, Shift -> silent send, Alt -> global.
  for (let code = 10; code <= 19; code++) {
    assert.deepEqual(M.consoleKey(ev(0x30 + (code - 9) % 10, 0, code, String((code - 9) % 10)), inside), {action: 'slot', slot: code - 9});
    assert.deepEqual(M.consoleKey(ev(0x21, Mod.Shift, code, '!'), inside), {action: 'send', slot: code - 9});
    assert.deepEqual(M.consoleKey(ev(0x31, Mod.Alt, code), inside), {action: 'switch', slot: code - 9});
  }
  // Unmapped printable keys jump to search with their text; modifiers/control keys do not.
  for (const [key, code, text] of [[0x41, 38, 'a'], [0x5a, 52, 'z'], [0x54, 28, 'T'], [0x2f, 61, '/'], [0xe9, 0, 'é']]) {
    const mods = text === 'T' ? Mod.Shift : 0;
    assert.deepEqual(M.consoleKey(ev(key, mods, code, text), inside), {action: 'search', text});
  }
  assert.equal(M.consoleKey(ev(0x41, Mod.Control, 38, '\u0001'), inside), null);
  assert.equal(M.consoleKey(ev(0x41, Mod.Meta, 38, 'a'), inside), null);
  assert.equal(M.consoleKey(ev(0x01000020, Mod.Shift, 50, ''), inside), null);  // bare Shift
  assert.equal(M.consoleKey(ev(Key.Backspace, 0, 22, '\b'), inside), null);
  // Escape unwinds: drag (always first, S1) -> rename -> armed close -> preview pan -> Home's chain.
  const chain = [[{renaming: true, armedClose: true, panned: true, dragging: true}, 'cancelDrag'],
    [{armedClose: true, panned: true, dragging: true}, 'cancelDrag'], [{panned: true, dragging: true}, 'cancelDrag'],
    [{armedClose: true, dragging: true}, 'cancelDrag'], [{dragging: true}, 'cancelDrag'],
    [{renaming: true, armedClose: true, panned: true}, 'cancelRename'], [{armedClose: true, panned: true}, 'disarm'],
    [{panned: true}, 'resetPan'], [{inConsole: true}, 'escape']];
  for (const [state, action] of chain) assert.deepEqual(M.consoleKey(ev(Key.Escape), state), {action}, JSON.stringify(state));
  // While renaming, the text field owns every key except Enter/Escape.
  assert.deepEqual(M.consoleKey(ev(Key.Return), {inConsole: true, renaming: true}), {action: 'commitRename'});
  assert.equal(M.consoleKey(ev(Key.T, 0, 28, 't'), {inConsole: true, renaming: true}), null);
  assert.equal(M.consoleKey(ev(0x31, 0, 10, '1'), {inConsole: true, renaming: true}), null);
}

// ---------------------------------------------------------------- B13: layout steps and labels
{
  // Omarchy 4.6: next is dwindle -> floating -> scrolling -> dwindle, back the reverse.
  assert.deepEqual(M.MODES, ['dwindle', 'floating', 'scrolling']);
  assert.equal(M.layoutStep('dwindle', 'floating'), 1);
  assert.equal(M.layoutStep('floating', 'scrolling'), 1);
  assert.equal(M.layoutStep('scrolling', 'dwindle'), 1);
  assert.equal(M.layoutStep('dwindle', 'scrolling'), -1);
  assert.equal(M.layoutStep('scrolling', 'floating'), -1);
  assert.equal(M.layoutStep('floating', 'dwindle'), -1);
  for (const mode of M.MODES) assert.equal(M.layoutStep(mode, mode), 0);
  assert.equal(M.layoutStep('tiling', 'dwindle'), null);
  assert.equal(M.layoutStep('dwindle', undefined), null);
  assert.equal(M.nextMode('scrolling'), 'dwindle');
  assert.equal(M.nextMode('dwindle', true), 'scrolling');
  assert.equal(M.nextMode('bogus'), 'floating');
  // The installed toggle script agrees with the model's cycle (skipped where Omarchy is absent).
  const toggle = path.join(process.env.OMARCHY_PATH || '/usr/share/omarchy', 'bin/omarchy-hyprland-workspace-layout-toggle');
  if (fs.existsSync(toggle)) {
    const script = fs.readFileSync(toggle, 'utf8');
    for (const [target, back] of [['next', false], ['back', true]]) {
      const arms = script.match(new RegExp('\\[\\[ \\$TARGET == "' + target + '" \\]\\]; then\\n\\s*case "\\$CURRENT_MODE" in\\n([\\s\\S]*?)\\n\\s*esac'))[1];
      const table = Object.fromEntries([...arms.matchAll(/(\w+)\) NEW_MODE=(\w+) ;;/g)].map(m => [m[1], m[2]]));
      for (const mode of M.MODES) assert.equal(M.nextMode(mode, back), table[mode] || 'dwindle', target + ' from ' + mode);
    }
  }
  // The Python planner agrees: one toggle forward, one back.
  const dual = snap('dual-stacked');
  for (const target of M.MODES) {
    const step = M.layoutStep(dual.workspaces.find(w => w.id === 11).mode, target);
    const result = JSON.parse(execFileSync('python3', ['-B', path.join(root, 'workspaces.py'), '--fixture',
      path.join(root, 'tests/fixtures/hypr/dual-stacked.json'), '--action', JSON.stringify({op: 'setLayout', id: 11, mode: target})], {encoding: 'utf8'}));
    const toggle = result.commands.find(argv => argv[0] === 'omarchy-hyprland-workspace-layout-toggle');
    assert.equal(step === 0 ? undefined : step === 1 ? 'next' : 'back', toggle ? (toggle[1] || 'next') : undefined, target);
  }

  assert.equal(M.normalizeLabel('  code\t  review\u0007 '), 'code review');
  assert.equal(M.normalizeLabel('a very long workspace label'), 'a very long work');
  assert.equal(M.normalizeLabel('🎧🎧🎧🎧🎧🎧🎧🎧🎧🎧🎧🎧🎧🎧🎧🎧🎧🎧'), '🎧'.repeat(16));
  assert.equal(M.normalizeLabel('hi\tthere\nnow'), 'hi there now');
  assert.equal(M.normalizeLabel('a\u0007 \u0007b'), 'a b');
  assert.equal(M.normalizeLabel('\u202eevil'), 'evil');
  for (const bad of [null, 3, {}, '   ', '\n\t']) assert.equal(M.normalizeLabel(bad), '');
  const many = {};
  for (let id = 50; id >= 1; id--) many[String(id)] = 'ws ' + id;
  Object.assign(many, {'0': 'zero', '-1': 'neg', '01': 'pad', 'abc': 'x', '12345': 'big', '7': '   ', '8': 42});
  const labels = M.normalizeLabels(many);
  assert.equal(Object.keys(labels).length, 40);
  assert.equal(labels['1'], 'ws 1');
  assert.equal(labels['42'], 'ws 42');
  assert.equal(labels['7'], undefined);
  assert.equal(labels['8'], undefined);
  for (const key of ['0', '-1', '01', 'abc', '12345', '50']) assert.equal(labels[key], undefined, key);
  for (const bad of [null, [], 'x', 3]) assert.deepEqual(M.normalizeLabels(bad), {});
  assert.deepEqual(M.setLabel({'11': 'code'}, 12, ' web  '), {'11': 'code', '12': 'web'});
  assert.deepEqual(M.setLabel({'11': 'code'}, 11, ''), {});
  assert.deepEqual(M.setLabel({'11': 'code'}, 0, 'x'), {'11': 'code'});
  // Moving a workspace renumbers it: the label follows, a stale label on the new id is dropped.
  assert.deepEqual(M.migrateLabel({'12': 'web', '3': 'old'}, 12, 3), {'3': 'web'});
  assert.deepEqual(M.migrateLabel({'3': 'old'}, 12, 3), {});
  assert.deepEqual(M.migrateLabel({'12': 'web'}, 12, 12), {'12': 'web'});
  assert.deepEqual(M.migrateLabel({'12': 'web'}, 12, 0), {'12': 'web'});
  const source = {'12': 'web'};
  M.migrateLabel(source, 12, 3);
  assert.deepEqual(source, {'12': 'web'}, 'inputs are not mutated');
}

// ---------------------------------------------------------------- contrast
{
  assert.equal(M.contrast('#000000', '#ffffff'), 21);
  assert.equal(M.contrast({r: 1, g: 1, b: 1}, {r: 0, g: 0, b: 0}), 21);
  assert.equal(M.contrast('#777777', '#777777'), 1);
  near(M.contrast('#808080', '#ffffff'), 3.95, 0.01);
  assert.equal(M.contrast('#ff000000', '#000000'), 1);  // #AARRGGBB: fully black RGB
  assert.equal(M.contrast('#80ffffff', '#000000'), 21);
  assert.equal(M.contrast('bogus', '#000000'), 1);
}

// ---------------------------------------------------------------- numeric order, drafts, preview
{
  const dual = snap('dual-stacked');
  // Inserted out of order (20, 13, named, guest 5): tabs read 1, 2, 3, 5, 10, then named alphabetically.
  const shuffled = JSON.parse(JSON.stringify(dual));
  const base = shuffled.workspaces.find(w => w.id === 12);
  shuffled.workspaces.unshift(Object.assign({}, base, {id: 20, name: '20', slot: 10}), Object.assign({}, base, {id: 13, name: '13', slot: 3}),
    Object.assign({}, base, {id: -9, name: 'name:zeta', slot: null, block: null, guest: true}),
    Object.assign({}, base, {id: -8, name: 'name:alpha', slot: null, block: null, guest: true}),
    Object.assign({}, base, {id: 5, name: '5', slot: 5, block: 0, guest: true}));
  assert.deepEqual(M.tabs(shuffled, 'HDMI-A-1', {}).map(t => t.number || t.label), ['1', '2', '3', '5', '10', 'alpha', 'zeta']);
  // Strictly by displayed number across monitors, ties by id, named last alphabetically (S6).
  assert.deepEqual(M.orderedWorkspaces(shuffled).map(w => w.id), [1, 11, 2, 12, 13, 5, 20, -8, -9]);
  assert.deepEqual([...new Set(M.windowRows(shuffled, 'all').map(r => r.workspace))], [1, 11, 2, 12]);

  // A draft takes the lowest free slot, sorts between real slots and counts as used.
  const gap = JSON.parse(JSON.stringify(dual));
  gap.workspaces.find(w => w.id === 12).id = 13;
  gap.workspaces.find(w => w.id === 13).slot = 3;
  const added = M.addDraft(gap, [], 'HDMI-A-1');
  assert.deepEqual([added.id, added.slot, added.error], [12, 2, undefined]);
  assert.deepEqual(M.tabs(gap, 'HDMI-A-1', {}, added.drafts).map(t => t.number + (t.draft ? '*' : '')), ['1', '2*', '3']);
  assert.equal(M.nextFreeSlot(gap, 'HDMI-A-1', added.drafts), 4);
  assert.equal(M.nextFreeSlot(gap, 'HDMI-A-1'), 2);
  assert.deepEqual(M.slotTarget(gap, 'HDMI-A-1', 2, added.drafts), {id: 12, slot: 2, monitor: 'HDMI-A-1', exists: false, shownOn: 'HDMI-A-1', elsewhere: false, draft: true});
  assert.deepEqual(M.addDraft(gap, added.drafts, 'HDMI-A-1').drafts.map(d => d.id), [12, 14]);
  assert.equal(M.addDraft(gap, [], 'HDMI-A-1', 3).error, 'exists');
  assert.equal(M.addDraft(gap, [], 'nope').error, 'stale');
  let full = [];
  for (let i = 0; i < 12; i++) { const r = M.addDraft(dual, full, 'eDP-1'); if (!r.error) full = r.drafts; else assert.equal(r.error, 'full') }
  assert.deepEqual(full.map(d => d.id), [3, 4, 5, 6, 7, 8, 9, 10]);
  // Drafts outside the monitor's block, duplicates and ones Hyprland now has are dropped.
  assert.deepEqual(M.normalizeDrafts(dual, [{id: 3, monitor: 'eDP-1'}, {id: 3, monitor: 'eDP-1'}, {id: 13, monitor: 'eDP-1'}, {id: 2, monitor: 'eDP-1'},
    {id: 1.5, monitor: 'eDP-1'}, null, {id: 14, monitor: 'HDMI-A-1'}]).map(d => d.id), [3, 14]);
  assert.deepEqual(M.removeDraft(gap, added.drafts, 12), []);

  // Preview: a valid local choice wins, else the live workspace.
  assert.equal(M.previewFor(dual, {}, [], 'eDP-1'), 1);
  assert.equal(M.previewFor(dual, {'eDP-1': 2}, [], 'eDP-1'), 2);
  assert.equal(M.previewFor(dual, {'eDP-1': 12}, [], 'eDP-1'), 1, 'another monitor\'s workspace is not a preview here');
  assert.equal(M.previewFor(dual, {'eDP-1': 3}, [{id: 3, monitor: 'eDP-1'}], 'eDP-1'), 3);
  assert.equal(M.previewFor(dual, {'eDP-1': 3}, [], 'eDP-1'), 1, 'a dismissed draft falls back to live');
  const lanes = M.lanes(dual, 'eDP-1', {}, [{id: 3, monitor: 'eDP-1'}], {'eDP-1': 3});
  assert.deepEqual(lanes.map(l => [l.name, l.preview, l.activeWorkspace, l.nextSlot]), [['HDMI-A-1', 11, 11, 3], ['eDP-1', 3, 1, 4]]);
  const previews = {'eDP-1': 1};
  assert.deepEqual(M.setPreview(previews, 'HDMI-A-1', 12), {'eDP-1': 1, 'HDMI-A-1': 12});
  assert.deepEqual(previews, {'eDP-1': 1}, 'inputs are not mutated');
}

// ---------------------------------------------------------------- S6: one display number (guests, multi-monitor All)
{
  const dual = snap('dual-stacked');
  const guests = JSON.parse(JSON.stringify(dual));
  const base = guests.workspaces.find(w => w.id === 12);
  // Guest 21 (block 2) and own 19 (slot 9) on HDMI-A-1, guest 13 (HDMI's block) on eDP-1, a named workspace.
  guests.workspaces.push(Object.assign({}, base, {id: 21, name: '21', slot: 1, block: 2, guest: true, windows: 1}),
    Object.assign({}, base, {id: 19, name: '19', slot: 9, block: 1, guest: false, windows: 1}),
    Object.assign({}, base, {id: 13, name: '13', monitor: 'eDP-1', slot: 3, block: 1, guest: true, windows: 1}),
    Object.assign({}, base, {id: -4, name: 'name:notes', slot: null, block: null, guest: true, windows: 1}));
  guests.windows.push(Object.assign({}, guests.windows[0], {address: '0xa21', workspace: 21}),
    Object.assign({}, guests.windows[0], {address: '0xa19', workspace: 19}),
    Object.assign({}, guests.windows[0], {address: '0xa13', workspace: 13, monitor: 'eDP-1'}),
    Object.assign({}, guests.windows[0], {address: '0xa04', workspace: -4}));
  const ws = id => guests.workspaces.find(w => w.id === id);
  assert.equal(M.displayNumber(ws(21), 1), 21, 'a guest shows its raw id');
  assert.equal(M.displayNumber(ws(19), 1), 9);
  assert.equal(M.displayNumber(ws(13), 0), 13);
  assert.equal(M.displayNumber(ws(-4)), null);
  assert.equal(M.displayText(ws(-4)), 'notes');
  assert.equal(M.displayText(ws(21), 1), '21');
  const all = M.windowRows(guests, 'all');
  const order = [...new Set(all.map(r => r.workspace))];
  assert.deepEqual(order, [1, 11, 2, 12, 19, 13, 21, -4]);
  // The All header number is the tab number: guest 21 reads "21", never "1".
  const headers = Object.fromEntries(all.map(r => [r.workspace, r.number]));
  assert.deepEqual(headers, {'1': '1', '11': '1', '2': '2', '12': '2', '19': '9', '13': '13', '21': '21', '-4': 'notes'});
  const tabNumbers = {};
  for (const lane of M.lanes(guests, 'eDP-1', {})) for (const tab of lane.tabs) tabNumbers[tab.id] = tab.number || tab.label;
  for (const [id, number] of Object.entries(headers)) assert.equal(tabNumbers[id], number, 'tab and All header agree for ' + id);
  // Python agrees on the snapshot order for the same rule.
  assert.deepEqual(M.orderedWorkspaces(dual).map(w => w.id), dual.workspaces.map(w => w.id));
}

// ---------------------------------------------------------------- S4 / S5 / S9: retained, draft labels, switchable
{
  const dual = snap('dual-stacked');
  const known = {};
  for (const w of dual.workspaces) known[w.id] = {id: w.id, monitor: w.monitor, windows: w.windows, guest: w.guest, slot: w.slot};
  // Workspace 12 vanishes (its windows were moved/closed) while another tab is viewed: retained as a draft.
  const gone = JSON.parse(JSON.stringify(dual));
  gone.workspaces = gone.workspaces.filter(w => w.id !== 12);
  gone.windows = gone.windows.filter(w => w.workspace !== 12);
  assert.deepEqual(M.retainVanished(known, gone, {}), [{id: 12, monitor: 'HDMI-A-1'}]);
  // Excluded (moved by Home), still holding a window, a removed monitor, or a guest: never retained.
  assert.deepEqual(M.retainVanished(known, gone, {12: true}), []);
  const holding = JSON.parse(JSON.stringify(gone));
  holding.windows.push(Object.assign({}, dual.windows.find(w => w.workspace === 12)));
  assert.deepEqual(M.retainVanished(known, holding, {}), []);
  const unplugged = JSON.parse(JSON.stringify(gone));
  unplugged.monitors = unplugged.monitors.filter(m => m.name !== 'HDMI-A-1');
  assert.deepEqual(M.retainVanished(known, unplugged, {}), []);
  assert.deepEqual(M.retainVanished({5: {id: 5, monitor: 'HDMI-A-1', guest: true, slot: 5}}, gone, {}), []);
  assert.deepEqual(M.retainVanished(null, gone, {}), []);

  // Draft labels stay local: set, shown on the tab, promoted only when the draft becomes real.
  let drafts = M.addDraft(dual, [], 'eDP-1').drafts;
  drafts = M.setDraftLabel(drafts, 3, '  Idea\tboard ');
  assert.deepEqual(M.normalizeDrafts(dual, drafts), [{id: 3, monitor: 'eDP-1', slot: 3, label: 'Idea board'}]);
  assert.equal(M.tabs(dual, 'eDP-1', {}, drafts).find(t => t.id === 3).label, 'Idea board');
  assert.deepEqual(M.promotedLabels(dual, drafts), [], 'still a draft: nothing to persist');
  const real = JSON.parse(JSON.stringify(dual));
  real.workspaces.push(Object.assign({}, dual.workspaces.find(w => w.id === 2), {id: 3, name: '3', slot: 3}));
  assert.deepEqual(M.promotedLabels(real, drafts), [{id: 3, label: 'Idea board'}]);
  // Discarded: the next draft in that slot has no label (nothing was persisted).
  const fresh = M.addDraft(dual, M.removeDraft(dual, drafts, 3), 'eDP-1');
  assert.equal(M.tabs(dual, 'eDP-1', {}, fresh.drafts).find(t => t.id === 3).label, '');
  // A retained real workspace (no local label) keeps its persisted label; a local "" clears it.
  assert.equal(M.draftLabel({id: 12, monitor: 'HDMI-A-1'}, {'12': 'web'}), 'web');
  assert.equal(M.draftLabel({id: 12, monitor: 'HDMI-A-1', label: ''}, {'12': 'web'}), '');
  assert.deepEqual(M.setDraftLabel(drafts, 99, 'x'), drafts, 'unknown ids are left alone');

  // Switchable: numbered, drafts, plain-named; not odd names or unknown ids.
  const named = JSON.parse(JSON.stringify(dual));
  named.workspaces.push({id: -2, name: 'notes', monitor: 'eDP-1', slot: null, block: null, guest: true, mode: 'dwindle', windows: 0},
    {id: -3, name: 'name:my notes', monitor: 'eDP-1', slot: null, block: null, guest: true, mode: 'dwindle', windows: 0});
  assert.equal(M.switchable(named, 11), true);
  assert.equal(M.switchable(named, 3, [{id: 3, monitor: 'eDP-1'}]), true);
  assert.equal(M.switchable(named, 3, []), false);
  assert.equal(M.switchable(named, -2), true);
  assert.equal(M.switchable(named, -3), false);
  assert.equal(M.switchable(named, 0), false);
}

console.log('Dicey Home workspace geometry, lanes, tabs, keys, layout steps, labels and contrast passed.');
