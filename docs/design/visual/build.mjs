// Writes one HTML file per screen into ./html. Run by render.mjs.
// One day is told on every screen: Sunday, December 20, 2026, on Juno's phone.
//   Deep End  8:00 the question's notification · 8:14 Juno locks in · 12:07 Miles locks in
//   Ripple    2:14 PM moment · 2:15 Miles posts · 2:38 Juno posts (24 min late)
//   Paddle    Week 3 of 16, Dec 14 to 20 · Juno on Scaled, Day 2 in progress from 5:10 PM
// 04 (and 21, 29) show the other branch of the same Ripple round: Juno posted first, at 2:17.
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  icon, photo, statusBar, homeBar, avatar, pondButton, miniAppBar, navBar, stateHeader, chip, infoCard,
  photoHalf, stateHalf, halfCaption, note, notesHeader, inputBar, toggle, keyboard, page,
} from './lib.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const out = join(here, 'html');
mkdirSync(out, { recursive: true });
const screens = {};

// =====================================================================================
// 01 InstaDuck feed, as built, plus the Pond button right of the heart
// =====================================================================================
const story = (emoji, label, g) =>
  `<div class="story"><div class="ring"><div><div style="background:linear-gradient(135deg,${g})">${emoji}</div></div></div><div class="lb">${label}</div></div>`;

function feedBody({ pondDot = true } = {}) {
  return `
  <div class="feedhead"><span class="wordmark">InstaDuck</span>${icon('chevron.down', 13, 'style="stroke-width:3.2;margin:6px 0 0 5px"')}
    <span style="flex:1"></span>
    <div class="ibtn">${icon('heart', 26)}<i class="dot"></i></div>
    ${pondButton({ dot: pondDot })}
  </div>
  <div class="stories">
    ${story('🌸', 'On this day', '#DDB95E,#A9AF3C')}${story('🎡', 'Japan', '#6F80E2,#7A3FC2')}${story('🦆', 'Portugal', '#D9E862,#6FBF3A')}${story('🌊', 'Dec 2024', '#DBD95C,#8FBF3F')}${story('🌴', 'Brooklyn', '#E5B45C,#C9A83F')}
  </div>
  <div style="position:absolute;top:213px;left:0;right:0">
    <div style="height:6px"></div>
    <div style="height:28px;display:flex;align-items:center;gap:9px;padding-left:13px;color:var(--label2)">${icon('sparkles', 17)}<span style="font:600 13px/18px Inter;letter-spacing:.1px">On this day · 1 year ago</span></div>
    <div style="height:40px;display:flex;align-items:center;padding:0 0 0 12px">
      <span class="av" style="width:32px;height:32px;background:linear-gradient(135deg,#E8875E,#C2A43C);font-size:15px">🎡</span>
      <div style="margin-left:10px;flex:1"><div style="font:600 14px/17px Inter;letter-spacing:-.1px">junoandmiles</div><div style="font:400 13px/16px Inter;letter-spacing:0">Brooklyn, NY</div></div>
      <div class="ibtn">${icon('ellipsis', 22)}</div>
    </div>
    <div style="height:6px"></div>
    <div style="height:295px;position:relative;background:linear-gradient(125deg,#F2BA6C,#B9B548 55%,#86B02E)">
      <div style="position:absolute;right:12px;top:12px;height:27px;padding:0 9px;border-radius:14px;background:rgba(0,0,0,.6);color:#fff;font:600 13px/27px Inter;letter-spacing:0">1/4</div>
      <div style="position:absolute;left:0;right:0;top:86px;text-align:center;font-size:84px;line-height:100px">🍝</div>
      <div style="position:absolute;left:0;right:0;top:198px;text-align:center;color:#fff;font:600 15px/20px Inter;text-shadow:0 1px 2px rgba(0,0,0,.25)">Brooklyn, NY</div>
    </div>
    <div style="height:44px;display:flex;align-items:center;padding:0 6px 0 5px;position:relative">
      <div class="ibtn" style="color:var(--like)">${icon('heart.fill', 27)}</div>
      <div class="ibtn">${icon('bubble', 26)}</div>
      <div style="position:absolute;left:0;right:0;top:19px;display:flex;justify-content:center;gap:5px">
        <i style="width:6px;height:6px;border-radius:3px;background:var(--link)"></i><i style="width:6px;height:6px;border-radius:3px;background:var(--label3)"></i><i style="width:6px;height:6px;border-radius:3px;background:var(--label3)"></i><i style="width:6px;height:6px;border-radius:3px;background:var(--label3)"></i></div>
      <span style="flex:1"></span><div class="ibtn">${icon('bookmark', 26)}</div>
    </div>
    <div style="padding:0 14px;font:400 14px/22px Inter;letter-spacing:-.05px">
      <div>Liked by <b style="font-weight:600">juno</b> and <b style="font-weight:600">miles</b></div>
      <div><b style="font-weight:600">junoandmiles</b> Saturday afternoon in Brooklyn</div>
      <div style="font-size:13px;color:var(--label2)">December 20, 2025</div>
    </div>
    <div style="height:20px"></div>
    <div style="height:28px;display:flex;align-items:center;gap:9px;padding-left:13px;color:var(--label2)">${icon('sparkles', 17)}<span style="font:600 13px/18px Inter;letter-spacing:.1px">On this day · 2 years ago</span></div>
    <div style="height:40px;display:flex;align-items:center;padding:0 0 0 12px">
      <span class="av" style="width:32px;height:32px;background:linear-gradient(135deg,#E8875E,#C2A43C);font-size:15px">🎡</span>
      <div style="margin-left:10px;flex:1"><div style="font:600 14px/17px Inter">junoandmiles</div><div style="font:400 13px/16px Inter">Lisbon, Portugal</div></div>
      <div class="ibtn">${icon('ellipsis', 22)}</div>
    </div>
  </div>
  <div class="tabbar"><div>${icon('house.fill', 27)}</div><div>${icon('magnifyingglass', 27, 'style="stroke-width:2.1"')}</div><div>${icon('map', 27)}</div>
    <div><span class="av" style="width:26px;height:26px;background:linear-gradient(135deg,#E8875E,#C2A43C);font-size:12px">🎡</span></div></div>`;
}

screens['01-feed-pond-button'] = page(statusBar('2:36') + feedBody() + homeBar());

// =====================================================================================
// 02 / 16 Switcher
// =====================================================================================
const tile = ({ app, glyph, name, glance, badge = '', current = false }) =>
  `<div class="tile app-${app}${current ? ' current' : ''}">
    <div class="top"><div class="disc">${icon(glyph, 22)}</div>${badge}</div><div style="flex:1;min-height:10px"></div>
    ${current ? `<div style="margin-bottom:6px">${chip('You were here', { cls: 'onwash' })}</div>` : ''}
    <div class="name">${name}</div>
    <div class="glance">${glance}</div></div>`;

function switcherLayers(time) {
  return `
  <div class="sw-back"><div class="zoom"><div class="screen">${feedBody()}</div></div></div>
  <div class="sw-veil"></div>
  ${statusBar(time)}
  <div class="bar" style="background:none">
    <span style="--ring-bg:transparent;display:flex">${avatar('juno', 32)}${avatar('miles', 32, 'pair-b')}</span>
    <div class="sp"></div><div class="ibtn">${icon('gearshape', 24)}</div>${pondButton({ active: true })}
  </div>
  <div style="position:absolute;top:109px;left:16px;right:16px">
    <div class="largeTitle">Juno &amp; Miles</div>
    <div class="subhead c2" style="margin-top:2px">1,747 days together</div>
    <div class="tiles" style="margin-top:18px">
      ${tile({ app: 'instaduck', glyph: 'photo.on.rectangle', name: 'InstaDuck', glance: '12 new photos', badge: '<span class="count">12</span>', current: true })}
      ${tile({ app: 'ripple', glyph: 'camera.aperture', name: 'Ripple', glance: 'Miles posted.<br>Your turn.', badge: '<i class="bdot"></i>' })}
      ${tile({ app: 'deepend', glyph: 'bubble.left.and.bubble.right', name: 'Deep End', glance: 'Both answered' })}
      ${tile({ app: 'paddle', glyph: 'dumbbell', name: 'Paddle', glance: 'Week 3 · Day 2 next' })}
    </div>
  </div>`;
}
const switcher = (theme) => page(switcherLayers('2:36') + homeBar(), { theme, cls: 'app-pond' });
screens['02-switcher'] = switcher('light');
screens['16-switcher-dark'] = switcher('dark');

// =====================================================================================
// Ripple
// =====================================================================================
const WEEK = [[14, 'ramen', 'park'], [15, 'cat', 'gym'], [16, 'sea', 'street'], [17, 'plants', 'ramen'], [18, 'park', 'cat'], [19, 'gym', 'sea']];
const thumb = (kind, a, b) =>
  kind === 'both' ? `<div class="th">${photo(a)}${photo(b)}</div>`
  : kind === 'mine' ? `<div class="th">${photo(a)}<div class="e"></div></div>`
  : kind === 'theirs' ? `<div class="th"><div class="e"></div><div class="s">${icon('lock.fill', 13)}</div></div>`
  : kind === 'none' ? `<div class="th none">${icon('minus', 16, 'style="stroke-width:2.4"')}</div>`
  : `<div class="th future"></div>`;
const dayCell = (n, kind, a, b, today = false) => `<div class="day ${kind}${today ? ' today' : ''}"><div class="dn">${n}</div>${thumb(kind, a, b)}</div>`;

function weekStrip(todayKind, streak, line) {
  return `<div class="pad" style="margin-top:14px">
    <div class="sec-title"><div class="headline">This week</div>
      <div class="footnote ct sb" style="display:flex;align-items:center;gap:4px">${icon('flame.fill', 15)}<span>${streak} days in a row</span></div></div>
    <div class="cal" style="margin-top:8px">
      ${WEEK.map(([n, x, y]) => dayCell(n, 'both', x, y)).join('')}${dayCell(20, todayKind, 'desk', 'market', true)}
    </div>
    ${line ? `<div class="footnote c2" style="margin-top:8px">${line}</div>` : ''}</div>`;
}
const pinned = (label, glyph, foot) => `<div class="bottombar plain"><div class="btn primary">${glyph ? icon(glyph, 22) : ''}${label}</div>${foot ? `<div class="footnote c2 center" style="margin-top:8px">${foot}</div>` : ''}</div>`;

const ripplePrompt = (theme) => page(`
  ${statusBar('2:37')}${miniAppBar('Ripple', 'calendar')}
  <div class="content">
    ${stateHeader('Time for today’s Ripple', 'The moment was at 2:14 PM, 23 min ago.')}
    <div class="dip" style="margin-top:14px">
      ${stateHalf('call', 'Your photo', 'Not taken yet')}
      ${stateHalf('sealed', 'Miles posted', '22 min ago. Post yours to see it.')}
    </div>
    <div class="caps">${halfCaption('juno', 'You')}${halfCaption('miles', 'Miles', { right: true })}</div>
    ${weekStrip('theirs', 12, 'Today makes 13 if you both post.')}
  </div>
  ${pinned('Open camera', 'camera.fill', 'On time ended at 2:19 PM. A late one still counts.')}
  ${homeBar()}`, { theme, cls: 'app-ripple' });
screens['03-ripple-prompt'] = ripplePrompt('light');

const rippleWaiting = (theme) => page(`
  ${statusBar('2:20')}${miniAppBar('Ripple', 'calendar')}
  <div class="content">
    ${stateHeader('Waiting for Miles', 'The moment was at 2:14 PM. You posted at 2:17 PM.')}
    <div class="dip" style="margin-top:14px">
      ${photoHalf('desk', 'selfieJuno')}
      ${stateHalf('wait', 'Miles hasn’t posted yet', 'Miles’s photo shows here once it’s posted.')}
    </div>
    <div class="caps">${halfCaption('juno', 'You', { timing: ['ok', 'On time'], caption: 'Desk lunch, again' })}${halfCaption('miles', 'Miles', { timing: ['none', 'Not yet'], right: true })}</div>
    <div class="pad" style="margin-top:14px">${infoCard('bell', 'You’ll get a notification when Miles posts', 'You don’t need to keep this open.', { tinted: true })}</div>
    ${weekStrip('mine', 12, 'Today counts once Miles posts.')}
  </div>
  ${homeBar()}`, { theme, cls: 'app-ripple' });
screens['04-ripple-waiting'] = rippleWaiting('light');

const rippleRevealed = (theme) => page(`
  ${statusBar('2:52')}${miniAppBar('Ripple', 'calendar')}
  <div class="content">
    ${stateHeader('You both posted', 'Sunday, December 20 · moment at 2:14 PM')}
    <div class="dip" style="margin-top:14px">
      ${photoHalf('desk', 'selfieJuno')}
      ${photoHalf('market', 'selfieMiles')}
    </div>
    <div class="caps">${halfCaption('juno', 'You', { timing: ['late', '24 min late'], caption: 'Desk lunch, again', heart: 'from' })}${halfCaption('miles', 'Miles', { timing: ['ok', 'On time'], caption: 'Oranges are back', heart: 'on', right: true })}</div>
    <div class="pad" style="margin-top:16px">
      ${notesHeader('Notes')}
      <div style="margin-top:4px">
        ${note('miles', 'Miles', '2:41 PM', 'Is that my mug?')}
        ${note('juno', 'Juno', '2:44 PM', 'It’s the house mug now.')}
        ${note('miles', 'Miles', '2:50 PM', 'Bring it home and we’ll talk.')}
      </div>
    </div>
  </div>
  ${inputBar('Add a note for Miles…')}
  ${homeBar()}`, { theme, cls: 'app-ripple' });
screens['05-ripple-revealed'] = rippleRevealed('light');
screens['17-ripple-revealed-dark'] = rippleRevealed('dark');

// History: December 2026 starts on a Tuesday.
function historyGrid() {
  const S = ['desk', 'market', 'plants', 'street', 'ramen', 'park', 'sea', 'gym', 'cat'];
  const cells = [];
  for (const d of ['S', 'M', 'T', 'W', 'T', 'F', 'S']) cells.push(`<div class="wd">${d}</div>`);
  cells.push('<div></div><div></div>');
  for (let n = 1; n <= 31; n++) {
    const a = S[(n * 2) % 9], b = S[(n * 5 + 3) % 9];
    const kind = n > 20 ? 'future' : n === 3 ? 'theirs' : n === 5 ? 'mine' : n === 7 ? 'none' : 'both';
    cells.push(n === 20 ? dayCell(20, 'both', 'desk', 'market', true) : n >= 14 && n <= 19 ? dayCell(n, 'both', WEEK[n - 14][1], WEEK[n - 14][2]) : dayCell(n, kind, a, b));
  }
  return cells.join('');
}
screens['06-ripple-history'] = page(`
  ${statusBar('2:53')}${navBar('History', { back: 'Ripple', trailing: `<div class="ibtn">${icon('gearshape', 24)}</div>` })}
  <div class="content">
    <div class="pad" style="margin-top:6px"><div class="card stats" style="padding:12px 16px">
      <div><div class="big ct">${icon('flame.fill', 22)}13</div><div class="footnote c2">days in a row</div></div>
      <div><div class="big">31</div><div class="footnote c2">longest run</div></div>
      <div><div class="big">79</div><div class="footnote c2">both posted</div></div>
    </div></div>
    <div class="pad" style="margin-top:8px;display:flex;align-items:center;justify-content:space-between"><div class="title3">December 2026</div>
      <div style="display:flex;margin-right:-10px"><div class="ibtn">${icon('chevron.left', 22, 'style="stroke-width:2.2"')}</div><div class="ibtn" style="color:var(--label3)">${icon('chevron.right', 22, 'style="stroke-width:2.2"')}</div></div></div>
    <div class="pad"><div class="cal">${historyGrid()}</div></div>
    <div class="pad" style="margin-top:12px"><div class="legend">
      <span><span class="sw"><i style="background:#C9853C"></i><i style="background:#6F86A3"></i></span>Both</span>
      <span><span class="sw"><i style="background:#C9853C"></i><i style="background:var(--fill2)"></i></span>Only you</span>
      <span><span class="sw"><i style="background:var(--fill2)"></i><i style="background:var(--wash);display:flex;align-items:center;justify-content:center;color:var(--accent)">${icon('lock.fill', 8)}</i></span>Stayed locked</span>
      <span><span class="sw" style="background:var(--bg2);box-shadow:inset 0 0 0 1px var(--sep);align-items:center;justify-content:center;color:var(--label2)">${icon('minus', 10, 'style="stroke-width:3"')}</span>Neither</span>
    </div>
    <div class="footnote c2" style="margin-top:8px">December so far: 17 days together.</div></div>
  </div>
  ${homeBar()}`, { cls: 'app-ripple' });

// =====================================================================================
// Deep End
// =====================================================================================
const Q_TODAY = 'Where were you when you first thought this might be something serious?';
const Q_YESTERDAY = 'Which would be the better pet for the two of you?';
const A_JUNO = 'On the Q train after that awful karaoke night. You fell asleep on my shoulder and I let us ride two stops past ours so I wouldn’t have to wake you.';
const A_MILES = 'Your old kitchen on Dean Street, the morning you burned the pancakes and laughed so hard you sat down on the floor.';

const qHeader = ({ pack, right, q, panel = true, small = false }) =>
  `<div class="${panel ? 'qpanel' : ''}"><div class="qrow"><span class="eyebrow">${pack}</span><span class="footnote c2">${right}</span></div><div class="question${small ? ' sm' : ''}">${q}</div></div>`;
const answerCard = ({ who, name, st, text, trailing = '', washed = false }) =>
  `<div class="card answer${washed ? ' washed' : ''}"><div class="answer-h">${avatar(who, 28)}<span class="who">${name}</span><span class="st">${st}</span><span class="sp"></span>${trailing}</div><div class="read">${text}</div></div>`;
const fromMiles = `<span class="from"><span style="color:var(--like)">${icon('heart.fill', 14)}</span>from Miles</span>`;
const heartBtn = (on) => `<div class="ibtn" style="color:${on ? 'var(--like)' : 'var(--label)'}">${icon(on ? 'heart.fill' : 'heart', 24)}</div>`;
const pairAv = (j, m) => `<span style="display:flex;--ring-bg:var(--bg)">${avatar('juno', 22, j ? '' : 'hollow')}<span style="width:4px"></span>${avatar('miles', 22, m ? '' : 'hollow')}</span>`;
const earlierRow = (when, q, j, m) =>
  `<div class="erow"><div class="grow"><div class="footnote c2">${when}</div><div class="body">${q}</div></div>${pairAv(j, m)}<span class="c3">${icon('chevron.right', 16, 'style="stroke-width:2.4"')}</span></div>`;

const deQuestionBody = (typed, withCaret) => `
    <div class="pad" style="margin-top:8px">${qHeader({ pack: 'Memory lane', right: 'Sunday, December 20', q: Q_TODAY })}</div>
    <div class="pad" style="margin-top:12px"><div class="card" style="padding:14px 16px;min-height:128px"><div class="read">${typed}${withCaret ? '<span class="caret"></span>' : ''}</div></div>
      <div class="footnote c2" style="margin-top:6px;padding:0 4px">Only you can see this until you both lock in.</div></div>`;

screens['07-deepend-question'] = page(`
  ${statusBar('8:12')}${miniAppBar('Deep End', 'clock.arrow.circlepath')}
  <div class="content">
    ${deQuestionBody(A_JUNO.replace(' you.', ''), true)}
    <div class="pad" style="position:absolute;left:0;right:0;bottom:348px"><div class="btn primary">${icon('lock.fill', 20)}Lock in answer</div></div>
  </div>
  ${keyboard(['you', 'your', 'up'])}
  ${homeBar()}`, { cls: 'app-deepend' });

screens['08-deepend-pick'] = page(`
  ${statusBar('8:22')}${navBar('Yesterday', { back: 'Deep End' })}
  <div class="content">
    <div class="pad" style="margin-top:8px">${qHeader({ pack: 'Just for fun', right: 'Pick one', q: Q_YESTERDAY })}</div>
    <div class="pad" style="margin-top:12px">${chip('Miles has answered', { tinted: true, glyph: 'lock.fill' })}</div>
    <div class="pad" style="margin-top:12px;display:grid;gap:10px">
      <div class="option on"><span class="rad">${icon('checkmark.circle.fill', 26)}</span>A polite dragon</div>
      <div class="option"><span class="rad">${icon('circle', 26)}</span>A rude unicorn</div>
    </div>
    <div class="pad" style="margin-top:20px"><div class="footnote c2" style="padding:0 4px 6px">Add a line, if you like</div>
      <div class="card" style="padding:12px 16px;border-radius:12px"><div class="read">It would at least say thank you.</div></div></div>
  </div>
  ${pinned('Lock in answer', 'lock.fill', 'Both answers show as soon as you lock in. You can’t change yours afterwards.')}
  ${homeBar()}`, { cls: 'app-deepend' });

const deWaiting = (theme) => page(`
  ${statusBar('8:20')}${miniAppBar('Deep End', 'clock.arrow.circlepath')}
  <div class="content">
    <div class="pad" style="margin-top:8px">${qHeader({ pack: 'Memory lane', right: 'Sunday, December 20', q: Q_TODAY, small: true })}</div>
    <div class="pad" style="margin-top:12px">${answerCard({ who: 'juno', name: 'You', st: 'Locked in at 8:14 AM', text: A_JUNO, trailing: `<span class="c2">${icon('lock.fill', 16)}</span>` })}</div>
    <div class="pad" style="margin-top:10px">${infoCard('hourglass', 'Miles hasn’t answered yet', 'Both answers show once Miles answers.')}</div>
    <div class="pad" style="margin-top:22px"><div class="title3">Earlier</div>
      <div style="margin-top:2px">
        ${earlierRow('Yesterday · Just for fun', Q_YESTERDAY, false, true)}
        ${earlierRow('Friday · Day to day', 'Which chore do you secretly not mind doing?', true, true)}
      </div></div>
  </div>
  ${homeBar()}`, { theme, cls: 'app-deepend' });
screens['09-deepend-waiting'] = deWaiting('light');

const deRevealed = (theme) => page(`
  ${statusBar('12:20')}${miniAppBar('Deep End', 'clock.arrow.circlepath')}
  <div class="content">
    <div class="pad" style="margin-top:10px">${qHeader({ pack: 'Memory lane', right: 'Sunday, December 20', q: Q_TODAY, panel: false, small: true })}</div>
    <div class="pad" style="margin-top:12px">${answerCard({ who: 'juno', name: 'You', st: '8:14 AM', text: A_JUNO, trailing: fromMiles })}</div>
    <div class="pad" style="margin-top:10px">${answerCard({ who: 'miles', name: 'Miles', st: '12:07 PM', text: A_MILES, trailing: heartBtn(true), washed: true })}</div>
    <div class="pad" style="margin-top:16px">
      ${notesHeader('Talk about it')}
      <div style="margin-top:4px">
        ${note('miles', 'Miles', '12:11 PM', 'Two stops?? You said the train skipped ours.')}
        ${note('juno', 'Juno', '12:16 PM', 'It was a very committed lie.')}
      </div>
    </div>
  </div>
  ${inputBar('Add a note for Miles…')}
  ${homeBar()}`, { theme, cls: 'app-deepend' });
screens['10-deepend-revealed'] = deRevealed('light');
screens['18-deepend-revealed-dark'] = deRevealed('dark');

// =====================================================================================
// Paddle
// =====================================================================================
const wk = (n, state) => `<div class="wk ${state}">${n}<small>${state === 'done' ? icon('checkmark', 12, 'style="stroke-width:3"') : state === 'now' ? 'now' : ''}</small></div>`;

screens['11-paddle-week'] = page(`
  ${statusBar('5:27')}${miniAppBar('Paddle', 'gearshape')}
  <div class="content">
    <div class="weeks" style="margin-top:6px">${wk(1, 'done')}${wk(2, 'done')}${wk(3, 'now')}${[4, 5, 6, 7, 8].map((n) => wk(n, '')).join('')}</div>
    <div class="pad" style="margin-top:12px"><div class="card washed">
      <div style="display:flex;align-items:baseline;justify-content:space-between"><div class="title1">Week 3 <span class="title3 c2" style="font-weight:400">of 16</span></div><div class="subhead c2 num">Dec 14 – 20</div></div>
      <div style="display:flex;align-items:center;gap:8px;margin-top:8px">${chip('Scaled', { cls: 'onwash' })}<span class="subhead c2">1 of 3 days done</span></div>
      <div class="progress" style="margin-top:12px;background:var(--bg)"><i style="width:14.6%"></i></div>
      <div class="footnote c2 num" style="display:flex;justify-content:space-between;margin-top:8px"><span>7 of 48 sessions done</span><span>13 weeks to go</span></div>
    </div></div>
    <div class="pad" style="margin-top:18px"><div class="headline">This week</div>
      <div class="card" style="padding:0;margin-top:8px">
        <div class="dcell"><div class="drow"><span class="ct">${icon('checkmark.circle.fill', 26)}</span><div class="grow"><div class="headline">Day 1 · Squats</div><div class="subhead c2 num">Thu, Dec 17 · 7 of 7 exercises</div></div><span class="c3">${icon('chevron.right', 16, 'style="stroke-width:2.4"')}</span></div></div>
        <div class="dcell"><div class="drow" style="padding-bottom:8px"><span class="ct">${icon('circle.lefthalf.filled', 26)}</span><div class="grow"><div class="headline">Day 2 · Bench</div><div class="subhead c2 num">Today · 1 of 9 exercises · 4 sets logged</div></div></div>
          <div style="padding:0 16px 14px"><div class="btn primary">Continue Day 2</div></div></div>
        <div class="dcell"><div class="drow"><span class="c2">${icon('circle', 26)}</span><div class="grow"><div class="headline">Day 3 · Deadlift, Front Squat</div><div class="subhead c2 num">10 exercises · not started</div></div><span class="c3">${icon('chevron.right', 16, 'style="stroke-width:2.4"')}</span></div></div>
      </div></div>
    <div class="pad" style="margin-top:12px"><div class="card" style="padding:0"><div class="drow">${avatar('miles', 36)}<div class="grow"><div class="headline">Miles’s log</div><div class="subhead c2">Full · Day 1 done Friday</div></div><span class="c3">${icon('chevron.right', 16, 'style="stroke-width:2.4"')}</span></div></div></div>
    <div class="footnote c2 center" style="margin-top:12px;display:flex;justify-content:center;align-items:center;gap:5px">${icon('checkmark', 13, 'style="stroke-width:2.6"')}All saved</div>
  </div>
  ${homeBar()}`, { cls: 'app-paddle' });

const fld = (v, cls = '') => `<div class="fld ${cls}">${v}</div>`;
/** SetRow. tg: target text; sub: the line under it (a percentage, "fixed", ""); state: 'done' | 'next' | ''. */
const setRow = (n, tg, sub, w, r, state, { running = false, focus = '', noteText = '' } = {}) => {
  const ctl = state === 'done' ? `<div class="ctl">${icon('checkmark.circle.fill', 28)}</div>`
    : state === 'next' ? `<div class="start">${running ? 'Done' : 'Start'}</div>`
    : `<div class="ctl">${icon('circle', 28)}</div>`;
  return `<div class="setrow ${state}"><span class="n">${n}</span><span class="tg">${tg}${sub ? `<small>${sub}</small>` : ''}</span>${fld(w, focus === 'w' ? 'focus' : '')}${fld(r, focus === 'r' ? 'focus' : '')}${ctl}${noteText ? `<span></span><span class="setnote">${noteText}</span>` : ''}</div>`;
};
const CARET = '<span class="caret" style="height:20px;vertical-align:-4px"></span>';
const moreBtn = `<div class="ibtn more">${icon('ellipsis', 22)}</div>`;
const lastLine = (label, text) => `<div class="ln p">${icon('clock.arrow.circlepath', 14)}<span><span class="c2">${label}</span> ${text}</span></div>`;
const linkLine = (text) => `<div class="ln p">${icon('link', 14)}<span>${text}</span></div>`;
/** ExerciseCard header: name, the exercise menu, then footnote lines (plan, what the percent is of, cues), superset, last time. */
const exHead = (name, lines, extra = '', { menu = true } = {}) =>
  `<div class="ex-h"><div class="title3">${name}</div>${menu ? moreBtn : ''}${lines.map((l) => `<div class="ln">${l}</div>`).join('')}${extra}</div>`;
const setHead = (unit = 'lb', target = 'Target') => `<div class="sethead"><span>Set</span><span>${target}</span><span>${unit}</span><span>Reps</span><span></span></div>`;
const exCard = (inner) => `<div class="pad" style="margin-top:12px"><div class="card" style="padding:0;overflow:hidden">${inner}</div></div>`;
/** A finished exercise, and a text exercise: one row. */
const oneRow = (glyph, cls, name, sub, trailing = icon('chevron.down', 16, 'style="stroke-width:2.4"')) =>
  `<div class="pad" style="margin-top:12px"><div class="card" style="padding:0"><div class="drow"><span class="${cls}">${icon(glyph, 26)}</span><div class="grow"><div class="headline">${name}</div><div class="subhead c2 num">${sub}</div></div>${trailing ? `<span class="c2" style="padding-right:4px">${trailing}</span>` : ''}</div></div></div>`;
const doneRow = (name, sub) => oneRow('checkmark.circle.fill', 'ct', name, sub);
const savedLine = (offline = false) => `<div class="footnote c2" style="display:flex;align-items:center;gap:4px">${offline ? icon('iphone', 13, 'style="stroke-width:2"') + 'Saved on this phone' : icon('checkmark', 13, 'style="stroke-width:2.6"') + 'All saved'}</div>`;
const sessionHead = (name, sub, pct, { offline = false, saved = true } = {}) => `<div class="pad" style="margin-top:6px">
      <div style="display:flex;align-items:baseline;justify-content:space-between"><div class="title2">${name}</div>${saved ? savedLine(offline) : ''}</div>
      <div class="subhead c2 num" style="margin-top:2px">${sub}</div>
      <div class="progress" style="margin-top:8px"><i style="width:${pct}%"></i></div>
    </div>`;
const timerBar = ({ label, time, of = '', rLabel, rText, button, pct = 0 }) => `<div class="timerbar"><div class="track"${of ? '' : ' style="visibility:hidden"'}><i style="width:${pct}%"></i></div><div class="in">
        <div><div class="caption sb">${label}</div><div style="display:flex;align-items:baseline;gap:6px"><span class="time">${time}</span>${of ? `<span class="subhead num">${of}</span>` : ''}</div></div>
        <div style="flex:1;text-align:right"><div class="caption">${rLabel}</div><div class="footnote sb num">${rText}</div></div>
        <div class="skip">${button}</div></div></div>`;
const sessionPage = ({ theme = 'light', time, back = 'Week 3', title = 'Day 2', body, bar = '', kb = '' }) => page(`
  ${statusBar(time)}${navBar(title, { back, trailing: `<div class="ibtn">${icon('ellipsis.circle', 24)}</div>` })}
  <div class="content">${body}</div>
  ${bar}${kb}
  ${homeBar(Boolean(bar) && !kb)}`, { theme, cls: 'app-paddle' });

const BENCH_HEAD = exHead('Bench', ['50% × 8 · 60% × 6 · 70% × 4 · 6 sets of 75% × 5 · 55% × max', 'Percent of your 95 lb max'], lastLine('Last week', '45 × 8 · 55 × 6 · 60 × 5 · 65 × 5'));
const benchRows = (done, { running = false, focus = '', typed = {} } = {}) => {
  const plan = [['50 × 8', '50%', 50, 8], ['55 × 6', '60%', 55, 6], ['65 × 4', '70%', 65, 4], ...Array.from({ length: 6 }, () => ['70 × 5', '75%', 70, 5]), ['50 × max', '55%', 50, 'max']];
  return plan.map(([tg, pct, w, r], i) => {
    const state = i < done ? 'done' : i === done ? 'next' : '';
    const f = i === done ? focus : '';
    return setRow(i + 1, tg, pct, typed.w && i === done ? typed.w : w, typed.r && i === done ? typed.r : r, state, { running, focus: f });
  });
};

function paddleSession(theme, { running = false, time = '5:24' } = {}) {
  const bar = running
    ? timerBar({ label: 'Bench · set 5', time: '0:42', rLabel: 'Now', rText: '70 lb × 5', button: 'Done' })
    : timerBar({ label: 'Rest', time: '0:37', of: 'of 2:00', rLabel: 'Next', rText: 'Set 5 · 70 lb × 5', button: 'Skip', pct: 31 });
  return sessionPage({ theme, time, bar, body: `
    ${sessionHead('Bench', 'Week 3 · Sun, Dec 20 · 1 of 9 exercises', 11)}
    ${doneRow('3 way shoulder series', '2 sets · 2.5 lb × 15')}
    ${exCard(BENCH_HEAD + setHead() + benchRows(4, { running }).join(''))}` });
}
screens['12-paddle-session'] = paddleSession('light');
screens['19-paddle-session-dark'] = paddleSession('dark');

const roRow = (n, tg, lg) => `<div class="setrow ro"><span class="n">${n}</span><span class="tg c2">${tg}</span><span class="lg">${lg}</span><span class="ct" style="display:flex;justify-content:flex-end">${icon('checkmark', 16, 'style="stroke-width:2.6"')}</span></div>`;
const roCard = (name, max, plan, rows, { cues = [], noteText = '' } = {}) => `<div class="pad" style="margin-top:12px"><div class="card" style="padding:0;overflow:hidden">
  ${exHead(name, [plan, max, ...cues], '', { menu: false })}
  <div class="sethead ro"><span>Set</span><span>Target</span><span>Logged</span><span></span></div>
  ${rows.map((r) => roRow(...r)).join('')}
  ${noteText ? `<div class="footnote" style="padding:10px 16px 12px;position:relative;border-top:0.5px solid var(--sep);margin-left:16px;padding-left:0"><span class="c2">Note</span> ${noteText}</div>` : '<div style="height:6px"></div>'}
</div></div>`;

screens['13-paddle-partner'] = page(`
  ${statusBar('5:29')}${navBar('Miles’s log', { back: 'Paddle' })}
  <div class="content">
    <div class="pad" style="margin-top:6px;display:flex;align-items:center;gap:12px;padding-right:6px">${avatar('miles', 36)}<div style="flex:1"><div class="headline">Miles</div><div class="subhead c2">Full · Day 1 done Friday</div></div><div class="textbtn" style="gap:5px">Week 3${icon('chevron.up.chevron.down', 14, 'style="stroke-width:2.4"')}</div></div>
    <div class="pad" style="margin-top:12px"><div class="card washed" style="padding:12px 16px;display:flex;align-items:center;gap:10px"><span style="color:var(--accent)">${icon('eye', 22)}</span><div class="subhead">You can look, not change. Only Miles logs here.</div></div></div>
    <div class="pad" style="margin-top:12px"><div class="seg"><div class="on">Day 1</div><div>Day 2</div><div>Day 3</div></div></div>
    <div class="pad footnote c2 num" style="margin-top:10px">Fri, Dec 18 · 7 of 7 exercises · 58 min</div>
    ${roCard('Cleanpulls', 'Percent of Miles’s 185 lb clean max', '50% × 5 · 60% × 4 · 70% × 3 · 5 sets of 80% × 3', [[1, '95 × 5', '95 × 5'], [2, '110 × 4', '110 × 4'], [3, '130 × 3', '130 × 3'], ['4–8', '150 × 3', '150 × 3']], { cues: ['From floor'] })}
    ${roCard('Hang Cleans', 'Percent of Miles’s 185 lb clean max', '50% × 5 · 60% × 4 · 6 sets of 75% × 3', [[1, '95 × 5', '95 × 5'], [2, '110 × 4', '110 × 4'], ['3–8', '140 × 3', '140 × 3']])}
  </div>
  ${homeBar()}`, { cls: 'app-paddle' });

// =====================================================================================
// 14 Pond settings (a sheet over the switcher)
// =====================================================================================
const appRow = (app, glyph, name, sub, { home = false, handle = false } = {}) =>
  `<div class="row app-${app}" style="--inset:58px;padding-right:${handle ? 12 : 16}px"><div class="appglyph">${icon(glyph, 19)}</div><div class="grow"><div class="ttl">${name}</div><div class="sub">${sub}</div></div>${home ? chip('Home') : ''}${toggle(true, home ? 'disabled' : '')}${handle ? `<span class="c3" style="margin-left:2px">${icon('line.3.horizontal', 22)}</span>` : ''}</div>`;

// The sheet at rest, and after "Change the order": the handles are out until "Done".
const pondSettings = (reordering) => page(`
  <div style="position:absolute;inset:0;background:#000"></div>
  <div style="position:absolute;left:14px;right:14px;top:50px;height:40px;border-radius:12px 12px 0 0;background:#8A8A8E"></div>
  ${statusBar('2:39', { onDark: true })}
  <div class="screen grouped app-pond" style="position:absolute;top:62px;height:790px;border-radius:12px 12px 0 0">
    <div style="height:54px;display:flex;align-items:center;justify-content:center;position:relative"><div class="headline">Pond settings</div><div class="headline ct" style="position:absolute;right:16px;top:0;height:54px;display:flex;align-items:center">Done</div></div>
    <div class="sec-h" style="margin-top:2px">Juno &amp; Miles</div>
    <div class="group">
      <div class="row" style="--inset:60px">${avatar('juno', 32)}<div class="grow"><div class="ttl">Juno</div><div class="sub">You · this iPhone</div></div></div>
      <div class="row" style="--inset:60px">${avatar('miles', 32)}<div class="grow"><div class="ttl">Miles</div><div class="sub">1 iPhone</div></div></div>
      <div class="row"><div class="grow ttl ct">Switch person</div></div>
    </div>
    <div class="sec-h">Mini apps</div>
    <div class="group">
      ${appRow('instaduck', 'photo.on.rectangle', 'InstaDuck', 'Your photos', { home: true, handle: reordering })}
      ${appRow('ripple', 'camera.aperture', 'Ripple', 'One photo a day, together', { handle: reordering })}
      ${appRow('deepend', 'bubble.left.and.bubble.right', 'Deep End', 'One question a day', { handle: reordering })}
      ${appRow('paddle', 'dumbbell', 'Paddle', 'Train together', { handle: reordering })}
      ${reordering ? '' : '<div class="row"><div class="grow ttl ct">Change the order</div></div>'}
    </div>
    <div class="sec-f">${reordering
      ? 'Drag a mini app by its handle. The order is the same for you both. Tap Done when it’s right.'
      : 'Pond always opens in InstaDuck. Off hides a mini app for you both and keeps what’s in it.'}</div>
    <div class="sec-h">Notifications</div>
    <div class="group">
      <div class="row"><div class="grow ttl">Ripple’s daily moment</div>${toggle()}</div>
      <div class="row"><div class="grow ttl">Today’s question</div>${toggle()}</div>
      <div class="row"><div class="grow ttl">When Miles posts or answers</div>${toggle()}</div>
    </div>
    <div class="sec-h">Invite</div>
    <div class="group"><div class="row" style="padding-right:4px"><div class="grow ttl">Invite code</div><div class="mono c2" style="font-size:16px;line-height:22px;margin-right:4px">demo.demo</div>
      <div class="ibtn">${icon('doc.on.doc', 22)}</div><div class="ibtn">${icon('square.and.arrow.up', 22)}</div></div></div>
  </div>
  ${homeBar()}`, { cls: 'app-pond' });

screens['14-pond-settings'] = pondSettings(false);
screens['46-pond-settings-reordering'] = pondSettings(true);

// =====================================================================================
// 15 Welcome
// =====================================================================================
const SCENE = `<svg viewBox="0 130 1024 1052" preserveAspectRatio="xMidYMin slice">
  <defs><linearGradient id="sky" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#8FEBD6"/><stop offset="1" stop-color="#2FB6C9"/></linearGradient><linearGradient id="water" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1590B8"/><stop offset="1" stop-color="#0A4F86"/></linearGradient>
  <g id="duck"><circle cx="583" cy="345" r="158" fill="#fff"/><path d="M517 487 C500 520 470 525 440 520 C300 500 185 540 185 650 C185 770 300 835 440 835 C620 835 730 740 730 600 C730 540 722 480 710 438 Z" fill="#fff"/><path d="M732 334 L834 372 L738 422 Z" fill="#FF7A1A" stroke="#FF7A1A" stroke-width="12" stroke-linejoin="round"/><circle cx="616" cy="318" r="27" fill="#26303A"/><path d="M291 652 Q370 760 487 711" fill="none" stroke="#BFEDE6" stroke-width="28" stroke-linecap="round"/></g>
  <clipPath id="above"><rect x="0" y="0" width="1024" height="700"/></clipPath></defs>
  <rect y="0" width="1024" height="1200" fill="url(#sky)"/>
  <g clip-path="url(#above)"><use href="#duck" transform="translate(-59.12 170.2) scale(0.68)"/><use href="#duck" transform="translate(1083.12 170.2) scale(-0.68 0.68)"/></g>
  <rect x="0" y="700" width="1024" height="500" fill="url(#water)"/>
  <g fill="none" stroke="#ffffff" stroke-linecap="round" stroke-width="26"><path d="M120 792 H440" opacity=".6"/><path d="M584 792 H904" opacity=".6"/><path d="M250 888 H774" opacity=".3"/></g></svg>`;

screens['15-welcome'] = page(`
  <div class="scene">${SCENE}</div>
  ${statusBar('9:41')}
  <div style="position:absolute;left:24px;right:24px;top:428px">
    <div class="largeTitle">Pond</div>
    <div class="body" style="margin-top:8px">One app for the two of you: your photos, one photo a day, one question a day, and training.</div>
  </div>
  <div style="position:absolute;left:24px;right:24px;bottom:42px">
    <div class="btn primary">Start a space</div>
    <div class="btn secondary" style="margin-top:12px">Join with an invite</div>
    <div class="footnote c2 center" style="margin-top:12px">Your partner joins with a code you share. No account, no password.</div>
  </div>
  ${homeBar()}`, { cls: 'app-pond' });

// =====================================================================================
// States the 19 screens do not show (experience 7.1 to 7.3, PLAN E4, E6, P2)
// =====================================================================================
screens['20-ripple-before-moment'] = page(`
  ${statusBar('9:05')}${miniAppBar('Ripple', 'calendar')}
  <div class="content">
    <div class="pad" style="margin-top:8px">${infoCard('bell', 'Today’s Ripple hasn’t happened yet.', 'You’ll both hear at the same time.', { tinted: true })}</div>
    <div class="sh" style="padding-top:18px"><div class="title2">Yesterday</div><div class="subhead">Saturday, December 19 · moment at 11:42 AM</div></div>
    <div class="dip" style="margin-top:12px">${photoHalf('gym', 'selfieJuno')}${photoHalf('sea', 'selfieMiles')}</div>
    <div class="caps">${halfCaption('juno', 'You', { timing: ['ok', 'On time'], caption: 'New plates', heart: 'from' })}${halfCaption('miles', 'Miles', { timing: ['late', '2 h late'], caption: 'Worth the ferry', heart: 'button', right: true })}</div>
    <div class="pad" style="margin-top:16px">${notesHeader('Notes')}<div style="margin-top:4px">${note('juno', 'Juno', 'Sat 2:10 PM', 'You went to the beach without me.')}</div></div>
  </div>
  ${inputBar('Add a note for Miles…')}
  ${homeBar()}`, { cls: 'app-ripple' });

const rippleSending = page(`
  ${statusBar('2:38')}${miniAppBar('Ripple', 'calendar')}
  <div class="content">
    ${stateHeader('Sending your photo', 'This takes a few seconds.')}
    <div class="dip" style="margin-top:14px">
      ${photoHalf('desk', 'selfieJuno', `<div class="sending">${chip('Sending…', { cls: 'onphoto' })}</div>`)}
      ${stateHalf('sealed', 'Miles posted', 'Unlocks when yours is delivered.')}
    </div>
    <div class="caps">${halfCaption('juno', 'You', { timing: ['late', '24 min late'], caption: 'Desk lunch, again' })}${halfCaption('miles', 'Miles', { right: true })}</div>
    ${weekStrip('theirs', 12, 'Today makes 13 once yours is delivered.')}
  </div>
  ${homeBar()}`, { cls: 'app-ripple' });
screens['21-ripple-sending'] = rippleSending;

screens['22-ripple-missed'] = page(`
  ${statusBar('2:54')}${navBar('Thu, Dec 3', { back: 'History' })}
  <div class="content">
    ${stateHeader('You missed this one', 'The moment was at 4:51 PM. The round closed the next day.')}
    <div class="dip" style="margin-top:14px">
      ${stateHalf('wait', 'No photo from you', 'You didn’t post that day.').replace(icon('hourglass', 24), icon('minus', 24))}
      ${stateHalf('sealed', 'Miles posted', 'It stays locked.')}
    </div>
    <div class="caps">${halfCaption('juno', 'You')}${halfCaption('miles', 'Miles', { timing: ['ok', 'On time'], right: true })}</div>
    <div class="pad footnote c2" style="margin-top:14px">You see a photo only on the days you post too.</div>
  </div>
  ${homeBar()}`, { cls: 'app-ripple' });

screens['23-deepend-lock-confirm'] = page(`
  ${statusBar('8:14')}${miniAppBar('Deep End', 'clock.arrow.circlepath')}
  <div class="content">
    ${deQuestionBody(A_JUNO, false)}
  </div>
  ${pinned('Lock in answer', 'lock.fill', '')}
  <div class="dim"></div>
  <div class="alert"><div class="t">Lock it in?</div><div class="m">You can’t change it afterwards.</div><div class="bs"><div>Cancel</div><div>Lock in</div></div></div>
  ${homeBar()}`, { cls: 'app-deepend' });

screens['24-deepend-history'] = page(`
  ${statusBar('8:21')}${navBar('Earlier questions', { back: 'Deep End', trailing: `<div class="ibtn">${icon('gearshape', 24)}</div>` })}
  <div class="content">
    <div class="pad" style="margin-top:2px">
      ${earlierRow('Today · Memory lane', Q_TODAY, true, false)}
      ${earlierRow('Yesterday · Just for fun', Q_YESTERDAY, false, true)}
      ${earlierRow('Friday · Day to day', 'Which chore do you secretly not mind doing?', true, true)}
      ${earlierRow('Thursday · Thank you notes', 'What did your partner teach you that you now use all the time?', true, true)}
      ${earlierRow('Wednesday · Warm-ups', 'What was the best single bite you ate this week?', true, true)}
      ${earlierRow('Tue, Dec 15 · Dreams and plans', 'Describe the view from the window of the home you daydream about.', true, true)}
      ${earlierRow('Mon, Dec 14 · Day to day', 'What tiny ritual do the two of you have that nobody else would understand?', true, true)}
      ${earlierRow('Sun, Dec 13 · The deep end', 'What can you handle now that would have flattened you five years ago?', true, true)}
    </div>
  </div>
  ${homeBar()}`, { cls: 'app-deepend' });

screens['25-paddle-variant'] = page(`
  ${statusBar('5:01')}${miniAppBar('Paddle', '')}
  <div class="content">
    ${stateHeader('Pick your program', '16 weeks, 3 days a week. Miles picks separately.')}
    <div class="pad" style="margin-top:16px;display:grid;gap:10px">
      <div class="option"><span class="rad">${icon('circle', 26)}</span><div>Full<div class="sub">The program as written.</div></div></div>
      <div class="option on"><span class="rad">${icon('checkmark.circle.fill', 26)}</span><div>Scaled<div class="sub">Kettlebell swings and hip thrusts in place of cleans, assisted pull ups, nothing above 85%.</div></div></div>
    </div>
    <div class="pad" style="margin-top:8px"><div class="btn plain">Import from Sprint Lift Log</div></div>
  </div>
  ${pinned('Start Week 1', '', 'You can change this in Paddle’s settings.')}
  ${homeBar()}`, { cls: 'app-paddle' });

screens['26-paddle-import'] = page(`
  <div style="position:absolute;inset:0;background:#000"></div>
  <div style="position:absolute;left:14px;right:14px;top:50px;height:40px;border-radius:12px 12px 0 0;background:#8A8A8E"></div>
  ${statusBar('5:03', { onDark: true })}
  <div class="screen grouped app-paddle" style="position:absolute;top:62px;height:790px;border-radius:12px 12px 0 0">
    <div style="height:54px;display:flex;align-items:center;justify-content:center;position:relative"><div class="body ct" style="position:absolute;left:16px;top:0;height:54px;display:flex;align-items:center">Cancel</div><div class="headline">Import a log</div><div class="headline ct" style="position:absolute;right:16px;top:0;height:54px;display:flex;align-items:center">Import</div></div>
    <div style="margin:4px 16px 0"><div class="seg"><div class="on">Passphrase</div><div>Paste backup</div></div></div>
    <div class="sec-h">Sprint Lift Log passphrase</div>
    <div class="group"><div class="row"><div class="grow ttl" style="letter-spacing:3px">••••••••••</div></div></div>
    <div class="sec-f">The phone fetches the log from the web app once. The passphrase is not kept.</div>
    <div class="sec-h">Whose log is this?</div>
    <div class="group">
      <div class="row"><div class="grow ttl">Full</div><span class="ct">${icon('checkmark', 20, 'style="stroke-width:2.4"')}</span></div>
      <div class="row"><div class="grow ttl">Scaled</div></div>
    </div>
    <div class="sec-f">The log doesn’t say whose it is. Pick the program it was logged on.</div>
    <div class="sec-h">What comes over</div>
    <div class="group"><div class="row"><div class="grow"><div class="ttl">Every logged day</div><div class="sub">Days already on this phone are kept as they are.</div></div></div></div>
    <div class="sec-f">If a set doesn’t fit the program, the import stops, says which day, and changes nothing.</div>
  </div>
  ${homeBar()}`, { cls: 'app-paddle' });

screens['27-paddle-set-running'] = paddleSession('light', { running: true, time: '5:26' });
screens['28-ripple-prompt-dark'] = ripplePrompt('dark');
screens['29-ripple-waiting-dark'] = rippleWaiting('dark');
screens['30-deepend-waiting-dark'] = deWaiting('dark');

// =====================================================================================
// Round 2: every Paddle exercise kind, the keypad, the Ripple camera, and the states the first round left to words
// =====================================================================================
const PROG = (pct, track = '') => `<div class="progress" style="${track}"><i style="width:${pct}%"></i></div>`;
const runCard = (name, lines, c, n) => exCard(`${exHead(name, lines)}
  <div class="cardfoot"><div class="grow"><div class="cnt"><span class="title1 num">${c}</span><span class="subhead c2 num">of ${n}</span>${c >= n ? `<span class="ct" style="align-self:center;display:flex">${icon('checkmark.circle.fill', 20)}</span>` : ''}</div>${PROG(Math.min(100, (c / n) * 100), 'background:var(--fill2)')}</div>
    <div class="stepbtn" style="width:52px">${icon('minus', 22, 'style="stroke-width:2.4"')}</div><div class="stepbtn" style="width:72px;margin-right:6px">${icon('plus', 22, 'style="stroke-width:2.4"')}</div></div>`);

// 31 A day not started: a text exercise, sets and reps with no percentage, cue lines.
screens['31-paddle-session-fresh'] = sessionPage({ time: '5:31', back: 'Week 5', title: 'Day 1', body: `
    ${sessionHead('Squats', 'Week 5 · Dec 28 – Jan 3 · 0 of 8 exercises', 0, { saved: false })}
    ${oneRow('circle', 'c2', 'Dynamic Warm-Up', 'Tap when done', '')}
    ${exCard(exHead('Hip Thrusts', ['4 sets of 10', 'In place of clean pulls'], lastLine('Last week', '95 × 10 · 95 × 10 · 105 × 10 · 105 × 10')) + setHead()
      + [1, 2, 3, 4].map((n) => setRow(n, '10 reps', '', n < 3 ? 95 : 105, 10, n === 1 ? 'next' : '')).join(''))}
    ${exCard(exHead('KB Swings', ['5 sets of 12', 'In place of hang cleans', 'Drive with the hips, arms just guide the bell']) + setHead()
      + [1, 2, 3, 4, 5].map((n) => setRow(n, '12 reps', '', '–', 12, '')).join(''))}` });

// 32 A total: sets until the reps add up. A superset line. A note on one set.
screens['32-paddle-session-total'] = sessionPage({ time: '5:52', body: `
    ${sessionHead('Bench', 'Week 3 · Sun, Dec 20 · 2 of 9 exercises', 22)}
    ${doneRow('Bench', '10 sets · top set 70 lb × 5')}
    ${exCard(exHead('Assisted Pull Ups', ['20 reps in total, in as many sets as it takes', 'Band or assist machine'], lastLine('Last week', '8 · 7 · 5')) + setHead('lb', '')
      + setRow(1, '', '', '–', 8, 'done') + setRow(2, '', '', '–', 6, 'done', { noteText: 'Green band from here' }) + setRow(3, '', '', '–', '', 'next')
      + `<div class="cardfoot"><div class="grow"><div class="cnt"><span class="headline num">14 of 20 reps</span></div>${PROG(70, 'background:var(--fill2)')}</div><div class="textbtn">${icon('plus', 18, 'style="stroke-width:2.4"')}Add set</div></div>`)}
    ${exCard(exHead('DB Incline Bench', ['5 sets of 6', 'Heavier'], linkLine('Superset with DB Row') + lastLine('Last week', '20 × 6 · 20 × 6 · 25 × 6 · 25 × 6 · 25 × 6')) + setHead()
      + [1, 2, 3, 4, 5].map((n) => setRow(n, '6 reps', '', 25, 6, '')).join(''))}`,
  bar: timerBar({ label: 'Rest', time: '1:12', of: 'of 2:00', rLabel: 'Next', rText: 'Set 3 · 6 reps to go', button: 'Skip', pct: 60 }) });

// 33 The end of the day: runs are counted, not timed. The day note. Add exercise.
screens['33-paddle-session-runs'] = sessionPage({ time: '6:31', body: `
    ${doneRow('Tricep Pushdowns', '5 sets · 30 lb × 8 · 25 lb × 20')}
    ${runCard('2 x 10 seconds Arm Action Drill', [], 2, 2)}
    ${runCard('14- 40s', ['45 sec recovery'], 6, 14)}
    <div class="pad" style="margin-top:12px"><div class="card" style="padding:12px 16px 14px"><div class="footnote c2">Day note</div><div class="body c2" style="margin-top:2px;min-height:44px">How it went, how you felt</div></div></div>
    <div class="pad" style="margin-top:4px"><div class="btn plain">${icon('plus', 20, 'style="stroke-width:2.4"')}Add exercise</div></div>
    <div class="footnote c2 center" style="margin-top:12px;display:flex;justify-content:center;align-items:center;gap:5px">${icon('checkmark', 13, 'style="stroke-width:2.6"')}All saved</div>` });

// 34 Typing a weight. The decimal pad has no return key, so the bar above it carries Done and the clock.
const keypad = (lead) => `<div class="kb" style="height:302px"><div class="kbar"><span class="num">${lead}</span><span class="sb">Done</span></div>
  <div class="kp">${['1', '2', '3', '4', '5', '6', '7', '8', '9'].map((k) => `<div class="k">${k}</div>`).join('')}<div class="k bare">.</div><div class="k">0</div><div class="k bare">${icon('delete.left', 26)}</div></div></div>`;
screens['34-paddle-keypad'] = sessionPage({ time: '5:25', body: exCard(BENCH_HEAD + setHead() + benchRows(4, { focus: 'w', typed: { w: `72.5${CARET}` } }).join('')), kb: keypad('Rest 0:52 of 2:00') });

// ---------- Ripple camera. The cover is always dark. ----------
const camTop = (text) => `<div class="top"><div class="ibtn">${icon('xmark', 24, 'style="stroke-width:2.2"')}</div><div class="subhead sb num">${text}</div></div>`;
const camPage = (time, inner) => page(`<div class="cam">${inner}</div>${statusBar(time, { onDark: true })}${homeBar(true)}`, { theme: 'dark', cls: 'app-ripple' });
screens['35-ripple-camera'] = camPage('2:37', `${camTop('23 min late')}
  <div class="vf">${photo('desk')}</div>
  <div class="footnote center" style="position:absolute;left:0;right:0;top:641px;color:var(--label2)">What’s in front of you first. Then the front camera.</div>
  <div class="shutter"><i></i></div>`);
screens['36-ripple-camera-now-you'] = camPage('2:37', `${camTop('23 min late')}
  <div class="vf">${photo('selfieJuno')}<div class="inset big">${photo('desk')}</div><div class="nowyou"><span>Now you</span></div></div>
  <div class="footnote center" style="position:absolute;left:0;right:0;top:641px;color:var(--label2)">The front photo takes itself.</div>
  <div class="shutter" style="opacity:.35"><i></i></div>`);
const reviewActs = (y, capText) => `<div style="position:absolute;left:16px;right:16px;top:${y}px">
    <div class="capfield">${capText}</div>
    <div style="display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1.6fr);gap:10px;margin-top:10px"><div class="btn secondary">Retake</div><div class="btn primary">Post</div></div></div>`;
screens['37-ripple-review'] = camPage('2:38', `${camTop('24 min late')}
  <div class="vf">${photo('desk')}<div class="inset big">${photo('selfieJuno')}</div></div>
  ${reviewActs(639, '<span style="color:var(--label2)">Add a caption</span>')}`);
screens['38-ripple-review-keyboard'] = page(`<div class="cam">${camTop('24 min late')}
  <div class="vf" style="left:89.5px;right:89.5px;top:103px;height:285px;border-radius:14px">${photo('desk')}<div class="inset big" style="left:9px;top:9px;width:61px;height:82px;border-radius:11px;box-shadow:0 0 0 2px #fff">${photo('selfieJuno')}</div></div>
  ${reviewActs(400, 'Desk lunch, again<span class="caret" style="height:22px;margin-right:auto"></span>')}</div>
  ${statusBar('2:38', { onDark: true })}${keyboard(['again', 'against', 'age'])}${homeBar(true)}`, { theme: 'dark', cls: 'app-ripple' });
screens['39-ripple-camera-denied'] = camPage('2:37', `${camTop('23 min late')}
  <div style="position:absolute;left:32px;right:32px;top:292px;text-align:center">
    <div style="width:64px;height:64px;border-radius:50%;background:var(--fill);margin:0 auto;display:flex;align-items:center;justify-content:center;color:var(--label2)">${icon('camera', 30)}</div>
    <div class="title2" style="margin-top:16px">Ripple needs the camera</div>
    <div class="body" style="margin-top:6px;color:var(--label2)">Pond can’t use the camera yet. Turn it on in Settings, then come back.</div>
  </div>
  <div style="position:absolute;left:16px;right:16px;bottom:42px"><div class="btn primary">Open Settings</div></div>`);

// 40 Deep End: your answer is on its way and your partner's is already in.
screens['40-deepend-sending'] = page(`
  ${statusBar('8:22')}${navBar('Yesterday', { back: 'Deep End' })}
  <div class="content">
    <div class="pad" style="margin-top:8px">${qHeader({ pack: 'Just for fun', right: 'Saturday, December 19', q: Q_YESTERDAY, small: true })}</div>
    <div class="pad" style="margin-top:12px"><div class="card answer"><div class="answer-h">${avatar('juno', 28)}<span class="who">You</span><span class="sp"></span>${chip('Sending…')}</div><div class="headline" style="margin-top:2px">A polite dragon</div><div class="read" style="margin-top:4px">It would at least say thank you.</div></div></div>
    <div class="pad" style="margin-top:10px">${infoCard('lock.fill', 'Miles has answered', 'Unlocks when yours is delivered.', { sealed: true })}</div>
    <div class="pad footnote c2" style="margin-top:10px;padding-left:20px;padding-right:20px">This takes a few seconds. Your answer is locked in and can’t be changed.</div>
  </div>
  ${homeBar()}`, { cls: 'app-deepend' });

// 41 Pond settings, lower half: each mini app's own settings, devices, diagnostics, leaving.

// 45 Deep End: a pick question once both have locked in. One card has the added line, one does not.
const pickAnswer = ({ who, name, st, option, line = '', trailing = '', washed = false }) =>
  `<div class="card answer${washed ? ' washed' : ''}"><div class="answer-h">${avatar(who, 28)}<span class="who">${name}</span><span class="st">${st}</span><span class="sp"></span>${trailing}</div><div class="headline" style="margin-top:2px">${option}</div>${line ? `<div class="read" style="margin-top:4px">${line}</div>` : ''}</div>`;
screens['45-deepend-pick-revealed'] = page(`
  ${statusBar('9:05')}${navBar('Yesterday', { back: 'Deep End' })}
  <div class="content">
    <div class="pad" style="margin-top:10px">${qHeader({ pack: 'Just for fun', right: 'Saturday, December 19', q: Q_YESTERDAY, panel: false, small: true })}</div>
    <div class="pad" style="margin-top:12px">${pickAnswer({ who: 'juno', name: 'You', st: '8:22 AM', option: 'A polite dragon', line: 'It would at least say thank you.', trailing: fromMiles })}</div>
    <div class="pad" style="margin-top:10px">${pickAnswer({ who: 'miles', name: 'Miles', st: 'Sat 9:40 PM', option: 'A rude unicorn', trailing: heartBtn(false), washed: true })}</div>
    <div class="pad" style="margin-top:16px">
      ${notesHeader('Talk about it')}
      <div style="margin-top:4px">
        ${note('miles', 'Miles', '8:51 AM', 'A dragon with manners is still a dragon in the flat.')}
        ${note('juno', 'Juno', '8:58 AM', 'And the unicorn would be rude about my cooking.')}
      </div>
    </div>
  </div>
  ${inputBar('Add a note for Miles…')}
  ${homeBar()}`, { cls: 'app-deepend' });

const setRowApp = (app, glyph, name) => `<div class="row app-${app}" style="--inset:58px"><div class="appglyph">${icon(glyph, 19)}</div><div class="grow ttl">${name}</div><span class="c3">${icon('chevron.right', 16, 'style="stroke-width:2.4"')}</span></div>`;
const navRow = (name, val = '') => `<div class="row"><div class="grow ttl">${name}</div>${val ? `<span class="val">${val}</span>` : ''}<span class="c3">${icon('chevron.right', 16, 'style="stroke-width:2.4"')}</span></div>`;
screens['41-pond-settings-more'] = page(`
  <div style="position:absolute;inset:0;background:#000"></div>
  <div style="position:absolute;left:14px;right:14px;top:50px;height:40px;border-radius:12px 12px 0 0;background:#8A8A8E"></div>
  ${statusBar('2:40', { onDark: true })}
  <div class="screen grouped app-pond" style="position:absolute;top:62px;height:790px;border-radius:12px 12px 0 0">
    <div style="height:54px;display:flex;align-items:center;justify-content:center;position:relative"><div class="headline">Pond settings</div><div class="headline ct" style="position:absolute;right:16px;top:0;height:54px;display:flex;align-items:center">Done</div></div>
    <div class="sec-h" style="margin-top:2px">Invite</div>
    <div class="group"><div class="row" style="padding-right:4px"><div class="grow ttl">Invite code</div><div class="mono c2" style="font-size:16px;line-height:22px;margin-right:4px">demo.demo</div>
      <div class="ibtn">${icon('doc.on.doc', 22)}</div><div class="ibtn">${icon('square.and.arrow.up', 22)}</div></div></div>
    <div class="sec-h">Settings for each mini app</div>
    <div class="group">
      ${setRowApp('instaduck', 'photo.on.rectangle', 'InstaDuck')}
      ${setRowApp('ripple', 'camera.aperture', 'Ripple')}
      ${setRowApp('deepend', 'bubble.left.and.bubble.right', 'Deep End')}
      ${setRowApp('paddle', 'dumbbell', 'Paddle')}
    </div>
    <div class="sec-f">The same settings each mini app opens from its own screen.</div>
    <div class="sec-h">This space</div>
    <div class="group">
      ${navRow('Time zone', 'Los Angeles')}
      ${navRow('Devices', '2')}
      ${navRow('Diagnostics')}
    </div>
    <div class="sec-h" style="margin-top:28px"></div>
    <div class="group"><div class="row"><div class="grow ttl" style="color:var(--destructive)">Leave this space on this phone</div></div></div>
    <div class="footnote c2 center" style="margin-top:22px">Pond 1.0 (412)</div>
  </div>
  ${homeBar()}`, { cls: 'app-pond' });

// 42 A space only one of the two has joined. The partner has a name from the start (the space is made with both names).
screens['42-ripple-solo'] = page(`
  ${statusBar('9:41')}${miniAppBar('Ripple', 'calendar')}
  <div class="content">
    <div class="pad" style="margin-top:8px">${infoCard('bell', 'Today’s Ripple hasn’t happened yet.', 'You’ll hear when it’s time.', { tinted: true })}</div>
    <div class="pad" style="margin-top:12px"><div class="card ask">
      <div class="top"><div class="info" style="padding:0;gap:12px"><div class="disc">${icon('person.badge.plus', 22)}</div><div><div class="headline">Miles hasn’t joined yet</div><div class="subhead c2">Ripple shows two photos side by side. Share the invite so Miles can join.</div></div></div></div>
      <div class="acts"><div style="font-weight:600">Share invite</div></div></div></div>
    <div class="pad" style="margin-top:22px"><div class="headline">This week</div><div class="subhead c2" style="margin-top:4px">Your photos show here from the first Ripple on.</div></div>
  </div>
  ${homeBar()}`, { cls: 'app-ripple' });

// 43 The notification ask, the first time Ripple or Deep End is opened. Also the empty editor.
screens['43-deepend-ask'] = page(`
  ${statusBar('8:10')}${miniAppBar('Deep End', 'clock.arrow.circlepath')}
  <div class="content">
    <div class="pad" style="margin-top:8px"><div class="card ask">
      <div class="top"><div class="info" style="padding:0;gap:12px"><div class="disc t">${icon('bell', 22)}</div><div><div class="headline">Get the nudge when it’s time?</div><div class="subhead c2">Pond tells you when today’s question is waiting and when Miles answers.</div></div></div></div>
      <div class="acts"><div>Not now</div><div>Turn on</div></div></div></div>
    <div class="pad" style="margin-top:12px">${qHeader({ pack: 'Memory lane', right: 'Sunday, December 20', q: Q_TODAY })}</div>
    <div class="pad" style="margin-top:12px"><div class="card" style="padding:14px 16px;min-height:128px"><div class="read c2">Write your answer</div></div>
      <div class="footnote c2" style="margin-top:6px;padding:0 4px">Only you can see this until you both lock in.</div></div>
  </div>
  <div class="bottombar plain"><div class="btn disabled">${icon('lock.fill', 20)}Lock in answer</div></div>
  ${homeBar()}`, { cls: 'app-deepend' });

// 44 InstaDuck's Profile as built, plus the Pond button. The menu button moves 44 points left.
const G = ['#F2BA6C,#A9AF3C', '#EBC86A,#9BB63C', '#7EE27A,#2FB57C', '#EBA06A,#C2A43C', '#EDB565,#A9AF3C', '#EE9A6C,#BFB03A'];
const E = ['🌸', '🌊', '☕', '🌴', '🌸', '🌅'];
screens['44-profile-pond-button'] = page(`
  ${statusBar('2:36')}
  <div class="feedhead"><span style="font:700 22px/28px 'Inter Display','Inter';letter-spacing:-0.4px">junoandmiles</span><span style="flex:1"></span>
    <div class="ibtn">${icon('line.3.horizontal', 26)}</div>${pondButton({ dot: true })}</div>
  <div style="position:absolute;top:103px;left:0;right:0">
    <div style="display:flex;align-items:center;padding:6px 16px 0"><span class="av" style="width:86px;height:86px;background:linear-gradient(135deg,#E8875E,#C2A43C);font-size:30px">🎡</span>
      <div style="flex:1;display:flex;margin-left:14px"><div class="pstat"><b>25</b><span>posts</span></div><div class="pstat"><b>8</b><span>places</span></div><div class="pstat"><b>19</b><span>days</span></div></div></div>
    <div style="padding:10px 16px 0;font:400 15px/19px Inter;letter-spacing:-.1px"><div style="font-weight:600">Juno &amp; Miles</div><div>Two people, one camera roll.</div><div class="c2">Together since March 9, 2022 · 1,747 days</div></div>
    <div style="display:flex;gap:6px;padding:14px 16px 0"><div class="btn secondary" style="min-height:33px;padding:6px;border-radius:8px;font-size:15px">Edit profile</div><div class="btn secondary" style="min-height:33px;padding:6px;border-radius:8px;font-size:15px">Share invite</div></div>
    <div style="display:flex;margin-top:22px;height:48px;border-bottom:0.5px solid var(--sep)"><div style="flex:1;display:flex;align-items:center;justify-content:center;box-shadow:inset 0 -1.5px 0 var(--label)">${icon('squareshape.split.3x3', 24)}</div><div style="flex:1;display:flex;align-items:center;justify-content:center;color:var(--label2)">${icon('bookmark', 24)}</div><div style="flex:1;display:flex;align-items:center;justify-content:center;color:var(--label2)">${icon('heart', 24)}</div></div>
    <div class="pgrid">${G.map((g, i) => `<div style="background:linear-gradient(135deg,${g})">${E[i]}</div>`).join('')}${G.slice(0, 3).map((g) => `<div style="background:linear-gradient(135deg,${g})"></div>`).join('')}</div>
  </div>
  <div class="tabbar"><div>${icon('house', 27)}</div><div>${icon('magnifyingglass', 27, 'style="stroke-width:2.1"')}</div><div>${icon('map', 27)}</div>
    <div><span class="av" style="width:26px;height:26px;background:linear-gradient(135deg,#E8875E,#C2A43C);font-size:12px;box-shadow:0 0 0 1.5px var(--bg),0 0 0 3px var(--label)">🎡</span></div></div>
  ${homeBar()}`);

for (const [name, html] of Object.entries(screens)) writeFileSync(join(out, name + '.html'), html);
export const names = Object.keys(screens).sort();
