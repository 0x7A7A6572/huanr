const assert = require('node:assert/strict');
const layout = require('../android/app/src/main/assets/content_layout.js');
const cases = [
  ['abandon\n\n[əˈbændən] vt.丢弃；放弃，抛弃','abandon'],
  ['前言。\n# 民法典𠮷🙂\n完整正文','# 民法典𠮷🙂'],
  ['# 标题\r\n正文','# 标题'],
  ['法律\n===\n条文','法律\n==='],
  ['没有合适标题的一段正文。',null],
  ['```\n# 不是标题\n```\n长正文。',null],
  ['::: answer\n# 隐藏标题\n:::\n正文。',null],
  ['- 列表\n正文',null], ['![图](https://x)\n正文',null],
  ['词汇🙂\n说明','词汇🙂'], ['é\n正文','é'],
  ['x'.repeat(49)+'\n正文',null],['\n\n',null],
  ['# 标题\n'+ '长正文🙂'.repeat(100000),'# 标题'],
];
for (const [text, expected] of cases) {
  const m=layout.matchTitle(text);
  assert.equal(m ? text.slice(m.start,m.end):null,expected);
  if(m) assert.equal(text.slice(0,m.start)+text.slice(m.start,m.end)+text.slice(m.end),text);
}
assert.equal(layout.theme(''),'general');
assert.equal(layout.theme('法律·民法'),'law');
assert.equal(layout.theme('四级词汇'),'vocabulary');
assert.equal(layout.matchTitle('这是完整正文。', '虚构标题'),null);
console.log(`Title matching, lossless ranges, Unicode, Markdown, empty tags, long body: ${cases.length} cases passed`);
// Execute the exact Android HTML script with a minimal DOM, for every existing
// template entry point. This catches missing substitutions and rendering loss.
const fs = require('node:fs');
const vm = require('node:vm');
const template = fs.readFileSync('android/app/src/main/assets/reminder_card.html','utf8');
const matcher = fs.readFileSync('android/app/src/main/assets/content_layout.js','utf8');
for(const style of ['splash','rewarded','afterMinutes','']) {
  for(const restore of [false,true]) {
    const source='abandon\n\n[əˈbændən] vt.丢弃；放弃，抛弃\n\n::: answer\n隐藏🙂\n:::\n\n尾部𠮷';
    const replacements={__LAYOUT_SCRIPT__:matcher,__AD_STYLE__:JSON.stringify(style),__TAG__:JSON.stringify(''),__FONT_SIZE__:'20',__ALIGN_CLASS__:'start',__ALIGN__:'start',__CONTENT__:JSON.stringify(source),__ANSWER__:'""',__HINT__:'""',__RESTORE_ANSWER__:String(restore)};
    let html=template;
    for(const [key,value] of Object.entries(replacements)) html=html.split(key).join(value);
    const nodes={content:{innerHTML:''}};
    const document={body:{setAttribute(){}},getElementById:id=>nodes[id],addEventListener(){}};
    const context={document};
    context.window=context;
    const script=html.match(/<script>([\s\S]*)<\/script>/)[1];
    vm.runInNewContext(script,context);
    const rendered=nodes.content.innerHTML;
    for(const value of ['abandon','[əˈbændən] vt.丢弃；放弃，抛弃','隐藏🙂','尾部𠮷']) {
      assert.equal(rendered.split(value).length-1,1, `${style}: duplicate or missing ${value}`);
    }
    assert.equal(rendered.includes('ad-title'),style==='splash'||style==='rewarded');
    assert.equal(rendered.includes('answer-mask'),!restore);
  }
}
console.log('Exact Android HTML script: splash/rewarded/midroll/floating, restore answers on/off passed');
// Native actions are siblings of WebView, not HTML overlays. Assert the actual
// three-path layout wiring separately rather than claiming browser geometry.
const native=fs.readFileSync('android/app/src/main/kotlin/com/huanri/huanri/ReminderMonitorService.kt','utf8');
const lightweight=native.slice(native.indexOf('private fun lightweightAction'),native.indexOf('private fun actionButton'));
assert.ok(lightweight.includes('setPadding(0, 0, 0, 0)'));
assert.ok(lightweight.includes('background = null'));
assert.ok(lightweight.includes('includeFontPadding = false'));
assert.ok(!lightweight.includes('roundedBackground'));
assert.ok(native.includes('panel.addView(tools, LinearLayout.LayoutParams(-1, -2))'));
assert.ok(!native.includes('container.addView(tools'));
const midroll=native.slice(native.indexOf('val actionArea = LinearLayout(this)'),native.indexOf('overlay.addView(panel'));
assert.ok(midroll.includes('lightweightAction("✓ 已记住"'));
assert.ok(!midroll.includes('closeButton'));
assert.ok(midroll.includes('completeReview(rememberCard = true)'));
const closeRow=native.slice(native.indexOf('val closeRow = LinearLayout(this)'),native.indexOf('// 共享知识卡 WebView'));
assert.ok(closeRow.includes('lightweightAction("× 关闭"'));
assert.ok(closeRow.includes('closeRow.addView(closeButton'));
assert.ok(closeRow.includes('Gravity.END'));
assert.ok(closeRow.includes('marginEnd = dp(24)'));
assert.ok(closeRow.includes('closeButton.setOnClickListener { closeReminder() }'));
assert.ok(!closeRow.includes('setPadding'));
assert.ok(native.indexOf('panel.addView(closeRow') < native.indexOf('panel.addView(cardWeb'));
const tools=native.slice(native.indexOf('val tools = LinearLayout(this)'),native.indexOf('if (closePolicy.method != CLOSE_MANUAL)',native.indexOf('val tools = LinearLayout(this)')));
assert.ok(!tools.includes('dp(48)'));
assert.ok(!tools.includes('setPadding'));
assert.ok(tools.includes('session.claim'));
assert.ok(tools.includes('expectedCardId = displayedId'));
console.log('Three native action layouts: borderless, zero padding, wrap content, right aligned inside panel; action ownership wiring passed');
