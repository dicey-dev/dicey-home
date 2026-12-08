const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const makeover = require('../Makeover.js');

// This integration check deliberately requires a real Omarchy installation.
const root = process.env.OMARCHY_PATH || '/usr/share/omarchy';
const stock = fs.readFileSync(path.join(root, 'shell/plugins/menu/Menu.qml'), 'utf8');
const output = makeover.transform(stock, 'file:///tmp/Search.js', 'file:///tmp/web-results.py');
assert.match(output, /Style\.space\(720\)/);
assert.match(output, /diceyAppendSearch\(rows, query\)/);
assert.ok(output.includes('/home" as DiceyHome'));
assert.ok(output.includes('DiceyHome.Home {'));
assert.ok(output.includes('HoverHandler { id: diceyHover; enabled: root.diceyFullscreenActive && panel.shown; onHoveredChanged: { if (!root.diceyFullscreenActive || !panel.shown) return; if (hovered) panel.diceyGrabFocus(); else { diceyFocusPulse.stop(); panel.diceyFocusGrab = false; panel.diceyPointerOutside = true } } }'));
assert.ok(output.includes('readonly property bool diceyOtherScreenFocused: !!panel.hasRevealed && !!panel.screen && !!panel.screen.name && !!Hyprland.focusedMonitor && Hyprland.focusedMonitor.name !== panel.screen.name'));
assert.ok(output.includes('Binding { target: panel; property: "shownKeyboardFocus"; value: (root.diceyFullscreenActive && !root.dmenuActive) ? ((panel.diceyPointerOutside || panel.diceyOtherScreenFocused) ? WlrKeyboardFocus.None : (panel.diceyFocusGrab ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand)) : WlrKeyboardFocus.Exclusive }'));
assert.equal((output.match(/^\s*onShownChanged:/gm) || []).length, 1);
assert.ok(output.includes('accent: String(Commons.Color.accent)'));
assert.doesNotMatch(output, /(?<!\.)\bColor\.accent/);
assert.equal((output.match(/onFilterTextChanged:/g) || []).length, 1);
// Home draws its own backdrop; the stock scrim must not double-darken it,
// while every other menu (and the delete confirm) keeps the stock scrim.
if (stock.includes('    Rectangle {\n      anchors.fill: parent\n      color: root.scrim\n    }'))
  assert.ok(output.includes('color: root.diceyFullscreenActive ? "transparent" : root.scrim'));
assert.ok(output.includes('scrim: root.scrim'));
if (stock.includes('id: filterInput')) {
  assert.equal((output.match(/id: filterInput/g) || []).length, 1);
  assert.match(output, /onFilterTextChanged: \{ if \(filterInput.text !== filterText\).*diceyQueueWeb\(\)/);
  assert.match(output, /else filterInput.forceActiveFocus\(\)/);
  assert.match(output, /target: filterInput/);
  assert.match(output, /visible: !root.filterText && !filterInput.preeditText/);
  assert.match(output, /readOnly: root.deleteConfirmOpen/);
}
if (stock.includes('Commons.I18n.rightToLeft ? "‹" : "›"'))
  assert.ok(output.includes('Commons.I18n.rightToLeft ? "‹" : "›"'));
// Route-specific stock widths may change, but duplicate/removed properties
// must still reject the entire transformation rather than partially adapt it.
const width = stock.match(/^  property int cardWidth: .*$/m)[0];
// Pre-4.6 menus keyed the width on activeMenu directly; 4.6 uses wideMenus.
const widthMutation = width.replace(/root.activeMenu === "[^"]+"/, 'root.activeMenu === "new.route"').replace('Style.space(520)', 'Style.space(560)');
assert.notEqual(widthMutation, width, 'the cardWidth mutation changes the installed menu');
assert.match(makeover.transform(stock.replace(width, widthMutation), 'Search.js', 'web.py'), /Style\.space\(720\)/);
assert.throws(() => makeover.transform(stock.replace(width, ''), 'Search.js', 'web.py'), /Unsupported Omarchy menu anchor: cardWidth/);
assert.throws(() => makeover.transform(stock.replace(width, width + '\n' + width), 'Search.js', 'web.py'), /Unsupported Omarchy menu anchor: cardWidth/);
for (const method of ['openDmenu', 'finishRequest', 'requestDeleteSelected', 'confirmDelete', 'evaluateGuards', 'resolveRoute', 'loadProviderForMenu', 'runAction']) {
  const start = stock.indexOf('  function ' + method + '(');
  assert.notEqual(start, -1, method + ' exists upstream');
  const end = stock.indexOf('\n  }', start + 1) + '\n  }'.length;
  // Preserve complete function bodies, including dmenu completion, uninstall,
  // guards and route resolution, rather than testing a synthetic menu fixture.
  assert.ok(output.includes(stock.slice(start, end).trimEnd()), method + ' is retained');
}
// --- Omarchy 4.6 menu shapes (and the pre-4.6 shapes they replaced) ---
const exactlyOnce = (text, part) => { assert.equal(text.split(part).length, 2, 'unique anchor: ' + part.slice(0, 60)); return text; };
const swap = (text, before, after) => exactlyOnce(text, before).replace(before, () => after);
const functionBody = (text, name) => {
  const start = text.indexOf('  function ' + name + '(');
  assert.notEqual(start, -1, name + ' exists');
  const end = text.indexOf('\n  function ', start + 1);
  return text.slice(start, end < 0 ? undefined : end);
};
const heightLine = stock.match(/^  property int visibleRowsHeight: (.*)$/m);
const batchedAppend = '    root.displayRows = rows\n    if (rows.length > 0) displayModel.append(rows)\n    layoutSerial += 1\n\n    root.settleCursor()';
const backButtonBlock = /          PanelActionButton \{\n            id: backButton\n[\s\S]*?\n          \}\n\n/;
const snapshotOpacity = 'opacity: root.isSnapshotRow(row.itemId) ? 0.85 : 0.52';
const fullscreenHeight = 'root.diceyFullscreenActive ? Math.max(0, panel.height - card.contentTopInset - card.contentBottomInset - root.headerHeight - root.contentSpacing * 2 - root.diceyFooterHeight) : ';

// visibleRowsHeight: the stock expression is wrapped verbatim, whichever signature it has.
assert.ok(output.includes('  property int visibleRowsHeight: ' + fullscreenHeight + heightLine[1]));
assert.throws(() => makeover.transform(stock.replace(heightLine[0], ''), 'Search.js', 'web.py'), /Unsupported Omarchy menu anchor: visibleRowsHeight/);
assert.throws(() => makeover.transform(stock.replace(heightLine[0], heightLine[0] + '\n' + heightLine[0]), 'Search.js', 'web.py'), /Unsupported Omarchy menu anchor: visibleRowsHeight/);
assert.throws(() => makeover.transform(stock.replace(heightLine[0], heightLine[0].replace('rowListHeight(layoutSerial,', 'rowListHeight(layoutSerial, 0,')), 'Search.js', 'web.py'), /Unsupported Omarchy menu anchor: visibleRowsHeight/);

// Search rows must be added before 4.6's rowListHeight() reads displayRows, only in rebuildDisplay.
const display = functionBody(output, 'rebuildDisplay');
assert.ok(display.indexOf('rows = root.diceyAppendSearch(rows, query)') >= 0, 'rebuildDisplay adds search rows');
assert.equal((output.match(/rows = root\.diceyAppendSearch\(rows, query\)/g) || []).length, 1);
assert.doesNotMatch(functionBody(output, 'rebuildDmenuDisplay'), /diceyAppendSearch|diceyQueueControlRows/);
if (stock.includes(batchedAppend)) {
  assert.ok(display.includes('    rows = root.diceyAppendSearch(rows, query)\n    root.displayRows = rows\n    if (rows.length > 0) displayModel.append(rows)\n    root.diceyQueueControlRows(rows, query)\n    layoutSerial += 1\n\n    root.settleCursor()'));
  assert.ok(display.indexOf('diceyAppendSearch') < display.indexOf('root.displayRows = rows'));
  assert.throws(() => makeover.transform(swap(stock, batchedAppend, batchedAppend.replace('rows.length > 0', 'rows.length')), 'Search.js', 'web.py'), /Unsupported Omarchy menu anchor/);
}

// 4.6's back button lives in the search container, never beside the breadcrumb.
if (stock.includes('id: backButton')) {
  assert.equal((output.match(/id: backButton/g) || []).length, 1);
  const search = output.indexOf('height: root.dmenuActive ? parent.height : Style.space(64)');
  const back = output.indexOf('id: backButton');
  assert.ok(search >= 0 && search < output.indexOf('id: diceySearchIcon') && output.indexOf('id: diceySearchIcon') < back && back < output.indexOf('id: filterInput'));
  assert.ok(output.includes('visible: !root.dmenuActive && root.activeMenu !== "root"'));
  assert.ok(output.includes('visible: !root.dmenuActive && !backButton.visible'));
  assert.ok(output.includes('anchors.left: root.dmenuActive ? parent.left : (backButton.visible ? backButton.right : diceySearchIcon.right)'));
  assert.ok(output.includes('onClicked: root.goBack()'));
  assert.doesNotMatch(output, /anchors\.left: backButton\.visible \? backButton\.right : parent\.left/);
  assert.throws(() => makeover.transform(swap(stock, 'anchors.leftMargin: backButton.visible ? Style.spacing.sm : 0', 'anchors.leftMargin: 3'), 'Search.js', 'web.py'), /Unsupported Omarchy menu anchor/);
}

// The snapshot rows keep their extra prominence.
if (stock.includes(snapshotOpacity)) {
  assert.ok(output.includes('color: row.hasCursor ? root.selectedText : root.foreground\n                  opacity: root.isSnapshotRow(row.itemId) ? 0.85 : 0.65'));
  assert.ok(!output.includes(snapshotOpacity));
}

// Backwards compatibility: rebuild the pre-4.6 shapes from the installed menu.
let older = stock;
if (stock.includes(batchedAppend)) {
  older = swap(older, heightLine[0], heightLine[0].replace('(layoutSerial, filterText', '(layoutSerial, displayModel.count, filterText').replace('(layoutSerial, filterText, searchDivider', '(layoutSerial, displayModel.count, filterText, searchDivider'));
  older = swap(older, batchedAppend, '    root.displayRows = rows\n    for (var k = 0; k < rows.length; k++) displayModel.append(rows[k])\n    layoutSerial += 1\n\n    root.settleCursor()');
}
if (stock.includes('id: backButton')) {
  exactlyOnce(older, 'id: backButton');
  older = older.replace(backButtonBlock, '');
  older = swap(older, '            anchors.left: backButton.visible ? backButton.right : parent.left\n            anchors.leftMargin: backButton.visible ? Style.spacing.sm : 0\n', '            anchors.left: parent.left\n');
}
older = older.replace(snapshotOpacity, 'opacity: 0.52');
const legacy = makeover.transform(older, 'file:///tmp/Search.js', 'file:///tmp/web-results.py');
assert.ok(legacy.includes('  property int visibleRowsHeight: ' + fullscreenHeight + 'root.dmenuActive ? dmenuRowListHeight(layoutSerial, displayModel.count, filterText)'));
assert.ok(legacy.includes('    rows = root.diceyAppendSearch(rows, query)\n    for (var k = 0; k < rows.length; k++) displayModel.append(rows[k])\n    root.diceyQueueControlRows(rows, query)'));
assert.ok(!legacy.includes('backButton'));
assert.ok(legacy.includes('anchors.left: root.dmenuActive ? parent.left : diceySearchIcon.right'));
assert.ok(legacy.includes('color: row.hasCursor ? root.selectedText : root.foreground\n                  opacity: 0.65'));
assert.equal((legacy.match(/id: filterInput/g) || []).length, 1);
assert.throws(() => makeover.transform(stock.replace('  property string filterText: ""', '  property string filterText: "changed"'), 'Search.js', 'web.py'), /Unsupported Omarchy menu anchor/);
// The stock fallback's runAction also uses the injected shell facade. It must
// forward summons, or return false so the stock command fallback can run.
const launcher = fs.readFileSync(path.join(__dirname, '../Launcher.qml'), 'utf8');
const facade = launcher.match(/readonly property var menuApi: (\(\{[\s\S]*?\}\))/)[1];
const calls = [];
const host = {applicationApi: {}, fullscreen: false, shell: {summon: (...args) => { calls.push(args); return true; }}};
const api = vm.runInNewContext(facade, {host});
assert.equal(api.appLibrary, host.applicationApi);
assert.equal(api.summon('omarchy.menu', '{"menu":"apps"}'), true);
assert.deepEqual(calls, [['omarchy.menu', '{"menu":"apps"}']]);
host.shell.summon = () => false;
assert.equal(api.summon('missing.plugin', '{}'), false);
host.shell = {};
assert.equal(api.summon('omarchy.menu', '{}'), false);
host.shell = null;
assert.equal(api.summon('omarchy.menu', '{}'), false);
console.log('Installed-menu compatibility passed.');
