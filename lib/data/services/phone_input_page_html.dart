import 'dart:convert';

/// The words on the page that [phoneInputPageHtml] makes.
class PhoneInputStrings {
  const PhoneInputStrings({
    required this.title,
    required this.idleTitle,
    required this.idleHint,
    required this.awayTitle,
    required this.awayHint,
    required this.placeholder,
    required this.submitLabel,
    required this.clearLabel,
    required this.connectedLabel,
    required this.lostMessage,
    required this.upLabel,
    required this.downLabel,
    required this.leftLabel,
    required this.rightLabel,
    required this.selectLabel,
    required this.backLabel,
    required this.homeLabel,
  });

  /// Heading while there is a field to type into.
  final String title;

  /// Shown while only the keys work, with how to get a field to type into.
  final String idleTitle;
  final String idleHint;

  /// Shown while the TV has something other than the app on screen.
  final String awayTitle;
  final String awayHint;
  final String placeholder;
  final String submitLabel;

  /// Names the clear button for screen readers.
  final String clearLabel;
  final String connectedLabel;

  /// Shown while the TV doesn't answer.
  final String lostMessage;

  /// Name the keys. Only the last two are also shown.
  final String upLabel;
  final String downLabel;
  final String leftLabel;
  final String rightLabel;
  final String selectLabel;
  final String backLabel;
  final String homeLabel;
}

/// The page that makes a phone the TV's remote control and keyboard. It is all in one piece, as the
/// phone may have no internet, and starts from [state], which has the same
/// shape as what the server answers to later requests.
String phoneInputPageHtml(PhoneInputStrings strings, Object state) {
  const escape = HtmlEscape();
  // A closing tag inside the text would end the script early.
  final start = jsonEncode(state).replaceAll('<', r'\u003c');
  final icon = Uri.encodeComponent(_logo);
  return '''
<!doctype html>
<html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover, interactive-widget=resizes-content">
<meta name="theme-color" content="#101010">
<meta name="color-scheme" content="dark">
<meta name="application-name" content="Moonfin">
<meta name="apple-mobile-web-app-title" content="Moonfin">
<meta name="format-detection" content="telephone=no">
<link rel="icon" href="data:image/svg+xml,$icon">
<title>Moonfin</title>
<style>
:root{--ground:#101010;--field:#2a2a2a;--line:#444;--text:#fff;--muted:#b3b3b3;--accent:#00a4dc;--warning:#ffc107}
*{box-sizing:border-box;margin:0}
html{background:var(--ground);-webkit-text-size-adjust:100%}
body{display:flex;flex-direction:column;min-height:100svh;max-width:28rem;margin:0 auto;font:1rem/1.5 system-ui,sans-serif;color:var(--text);
  padding:max(1rem,env(safe-area-inset-top)) max(1.25rem,env(safe-area-inset-right)) max(1rem,env(safe-area-inset-bottom)) max(1.25rem,env(safe-area-inset-left))}
header{display:flex;align-items:center;justify-content:space-between;gap:.75rem;min-height:2.25rem;margin-bottom:1.25rem}
.brand{display:flex;align-items:center;gap:.5rem;font-size:1.125rem;font-weight:600}
.brand svg{width:2rem;height:2rem;flex:none}
main{flex:1;display:flex;flex-direction:column}
.pill{position:relative;display:flex;align-items:center;gap:.5rem;min-height:2rem;padding:.25rem .8rem;border:1px solid var(--line);border-radius:1rem;font-size:.875rem;line-height:1.3}
.dot{width:.6rem;height:.6rem;border-radius:50%;border:2px solid var(--muted);flex:none}
.retry{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;gap:.35rem;visibility:hidden}
.retry i{width:.45rem;height:.45rem;border-radius:50%;background:var(--warning);animation:retry 1.2s infinite}
.retry i:nth-child(2){animation-delay:.2s}
.retry i:nth-child(3){animation-delay:.4s}
/* What belongs to the other states keeps its place, so the keys never move. */
#typing,.head{display:grid}
#typing>*,.head>*{grid-area:1/1}
.head{align-items:end;margin-bottom:1rem}
h1{font-size:1.5rem;font-weight:600;line-height:1.3;text-wrap:balance}
#lost{color:var(--warning);line-height:1.4}
.box{position:relative}
input{display:block;width:100%;height:4rem;padding:0 3.5rem 0 1.1rem;font:inherit;font-size:1.25rem;color:var(--text);background:var(--field);border:2px solid var(--accent);border-radius:.75rem;outline:0;-webkit-appearance:none;appearance:none}
input::placeholder{color:var(--muted);opacity:1}
input:focus{box-shadow:0 0 0 4px rgba(0,164,220,.35)}
button{font:inherit;color:inherit;border:0;cursor:pointer;touch-action:manipulation;-webkit-tap-highlight-color:transparent}
#clear{position:absolute;top:.5rem;right:.4rem;width:3rem;height:3rem;display:grid;place-items:center;background:none;border-radius:50%;color:var(--muted)}
#clear svg{width:1.5rem;height:1.5rem}
input:placeholder-shown+#clear{visibility:hidden}
#done{width:100%;min-height:3.5rem;margin-top:.875rem;padding:.5rem 1.25rem;font-size:1.125rem;font-weight:600;color:var(--ground);background:var(--accent);border-radius:.75rem}
#done:active{background:#4cc3ea}
button:focus-visible{outline:3px solid var(--text);outline-offset:2px}
.ring button:focus-visible{outline:0;background:#555}
#idle,#away{align-self:center}
#idle p,#away p{margin-top:.5rem;color:var(--muted)}
#pad{border:0;padding:0;min-width:0;width:15rem;margin:auto;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none}
#pad:disabled{opacity:.4}
#pad button{touch-action:none}
#pad svg{width:1.75rem;height:1.75rem;flex:none}
.ring{position:relative;width:15rem;height:15rem;margin:0 auto 1rem;border-radius:50%;overflow:hidden;background:var(--field)}
/* Each arrow is a whole quarter of the ring, so it is easy to hit unseen. */
.ring button{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;padding:1.2rem;background:var(--field)}
#up{clip-path:polygon(0 0,100% 0,50% 50%);align-items:start}
#right{clip-path:polygon(100% 0,100% 100%,50% 50%);justify-content:end}
#down{clip-path:polygon(0 100%,100% 100%,50% 50%);align-items:end}
#left{clip-path:polygon(0 0,0 100%,50% 50%);justify-content:start}
.ring #select{inset:calc(50% - 2.75rem);padding:0;border:.35rem solid var(--ground);border-radius:50%;font-size:1.25rem;font-weight:600}
.pair{display:grid;grid-template-columns:1fr 1fr;gap:.75rem}
.pair button{display:flex;align-items:center;justify-content:center;gap:.5rem;min-height:3.5rem;padding:.25rem .5rem;background:var(--field);border-radius:1.75rem;line-height:1.2}
.pair svg{width:1.4rem;height:1.4rem}
#pad button[data-down]{background:var(--accent);color:var(--ground)}
#idle,#away,#lost,body[data-state=idle] form,body[data-state=away] form,body[data-state=lost] #title{visibility:hidden}
body[data-state=idle] #idle,body[data-state=away] #away,body[data-state=lost] #lost{visibility:visible}
body[data-state=idle] input+#clear,body[data-state=away] input+#clear{visibility:hidden}
body[data-state=ready] .dot,body[data-state=idle] .dot{border-color:var(--accent);background:var(--accent)}
body[data-state=ready] input{animation:arrive .9s ease-out}
body[data-state=lost] input{border:2px dashed var(--line);color:var(--muted);background:var(--ground)}
body[data-state=lost] #done{color:var(--muted);background:var(--field)}
body[data-state=lost] .pill{border-color:var(--warning)}
body[data-state=lost] .dot,body[data-state=lost] #connected{visibility:hidden}
body[data-state=lost] .retry{visibility:visible}
.spoken{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}
@keyframes arrive{from{box-shadow:0 0 0 0 rgba(0,164,220,.7)}to{box-shadow:0 0 0 1rem rgba(0,164,220,0)}}
@keyframes retry{0%,60%,100%{opacity:.3}30%{opacity:1}}
@media (max-height:44rem){
  header{margin-bottom:.75rem}
  .head{margin-bottom:.625rem}
  h1{font-size:1.25rem}
  #lost,#idle p,#away p{font-size:.9375rem}
  input{height:3.25rem}
  #clear{top:.125rem}
  #done{min-height:3rem;margin-top:.625rem}
  #pad,.ring{width:11rem}
  .ring{height:11rem;margin-bottom:.75rem}
  .ring button{padding:.8rem}
  .ring #select{inset:calc(50% - 2.1rem);border-width:.25rem}
  #pad{width:14rem;padding-top:.75rem}
}
@media (orientation:landscape) and (min-width:30rem) and (max-height:30rem){
  body{max-width:52rem;padding-top:max(.5rem,env(safe-area-inset-top));padding-bottom:max(.5rem,env(safe-area-inset-bottom))}
  header{margin-bottom:0}
  main{flex:1;display:grid;grid-template-columns:1fr 14rem;gap:2rem;align-items:center}
}
@media (prefers-reduced-motion:reduce){*{animation:none!important}}
</style></head><body data-state="lost">
<header>
<div class="brand">$_logo<span>Moonfin</span></div>
<div class="pill"><span class="dot"></span><span id="connected">${escape.convert(strings.connectedLabel)}</span><span class="retry"><i></i><i></i><i></i></span></div>
</header>
<main>
<div id="typing">
<form id="form">
<div class="head"><h1 id="title">${escape.convert(strings.title)}</h1><p id="lost">${escape.convert(strings.lostMessage)}</p></div>
<div class="row">
<div class="box">
<input id="text" type="text" disabled autocomplete="off" autocapitalize="off" enterkeyhint="done" maxlength="4000" aria-labelledby="title" placeholder="${escape.convert(strings.placeholder)}">
<button id="clear" type="button" aria-label="${escape.convert(strings.clearLabel)}"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg></button>
</div>
<button id="done">${escape.convert(strings.submitLabel)}</button>
</div>
</form>
<section id="idle">
<h1 id="idleTitle">${escape.convert(strings.idleTitle)}</h1>
<p>${escape.convert(strings.idleHint)}</p>
</section>
<section id="away">
<h1 id="awayTitle">${escape.convert(strings.awayTitle)}</h1>
<p>${escape.convert(strings.awayHint)}</p>
</section>
</div>
<fieldset id="pad" disabled>
<div class="ring">
<button id="up" type="button" aria-label="${escape.convert(strings.upLabel)}"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.25" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 15l7-7 7 7"/></svg></button>
<button id="left" type="button" aria-label="${escape.convert(strings.leftLabel)}"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.25" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg></button>
<button id="right" type="button" aria-label="${escape.convert(strings.rightLabel)}"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.25" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 5l7 7-7 7"/></svg></button>
<button id="down" type="button" aria-label="${escape.convert(strings.downLabel)}"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.25" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 9l7 7 7-7"/></svg></button>
<button id="select" type="button" aria-label="${escape.convert(strings.selectLabel)}">OK</button>
</div>
<div class="pair">
<button id="back" type="button"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.25" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 5L4 10l5 5M4 10h10a5 5 0 0 1 0 10h-3"/></svg><span>${escape.convert(strings.backLabel)}</span></button>
<button id="home" type="button"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.25" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 11l8-7 8 7v9h-5v-6h-6v6H4z"/></svg><span>${escape.convert(strings.homeLabel)}</span></button>
</div>
</fieldset>
</main>
<p id="spoken" class="spoken" role="status"></p>
<script>
const form = document.getElementById('form');
const field = document.getElementById('text');
const pad = document.getElementById('pad');
const client = Math.random().toString(36).slice(2);
let session = null;  // which field on the TV this types into, if any
let agreed = '';     // the text both sides had last
let unsent = null;   // {text, submit} the TV has yet to get
let tried = [];      // sends that got no answer, but may have arrived
let refused = 0;     // conflicts in a row
let sending = false;
let composing = false;
let sequence = 0;
let edits = 0;
let sends = 0;

// ready: a field to type into. idle: none on the TV now, but the keys work.
// away: the TV shows something else, and takes nothing. lost: no answer. A
// field stays usable while lost, so a short network drop doesn't close the
// phone's keyboard or interrupt typing.
function show(state) {
  if (document.body.dataset.state === state) return;
  pad.disabled = state === 'lost' || state === 'away';
  if (pad.disabled) release();
  document.body.dataset.state = state;
  const heading = {ready: 'title', idle: 'idleTitle', away: 'awayTitle', lost: 'lost'}[state];
  document.getElementById('spoken').textContent = document.getElementById(heading).textContent;
}

async function ask(path, options, abort = new AbortController(), timeout = 3000) {
  const timer = setTimeout(() => abort.abort(), timeout);
  try {
    const res = await fetch(path, {...options, cache: 'no-store', signal: abort.signal});
    if (res.status === 409) return {state: await res.json()};
    if (!res.ok) throw new Error(res.status);
    return {state: options ? null : await res.json()};
  } finally {
    clearTimeout(timer);
  }
}

function setText(text) {
  agreed = text;
  const old = field.value;
  if (old === text) return;
  let same = 0;
  while (same < old.length && same < text.length && old[same] === text[same]) same++;
  // The caret stays at the end, or beside the characters it was beside.
  const move = (at) => at === old.length ? text.length
    : at <= same ? at : Math.max(same, text.length - (old.length - at));
  const start = move(field.selectionStart);
  const end = move(field.selectionEnd);
  field.value = text;
  // Some phones focus a field when its selection is set.
  if (document.activeElement === field) field.setSelectionRange(start, end);
}

// Ends the word the phone is still composing without sending it.
function dropComposition() {
  if (!composing) return;
  composing = false;
  field.blur();
  field.focus();
}

function take(state, fresh) {
  if (state.session !== session) {
    // Whatever is left here belongs to an earlier field.
    session = null;
    dropComposition();
    unsent = null;
    tried = [];
    field.value = agreed = state.text;
    session = state.session;
    field.disabled = !session;
  } else if (fresh && !composing && !sending && !unsent) {
    setText(state.text);
  }
  show(!state.inFront ? 'away' : session ? 'ready' : 'idle');
  send();
}

// Makes the edit that turned base into mine on theirs, keeping what both added.
function merge(base, mine, theirs) {
  // By whole characters, so that no emoji is split.
  [base, mine, theirs] = [[...base], [...mine], [...theirs]];
  const change = (text) => {
    const shorter = Math.min(base.length, text.length);
    let start = 0;
    while (start < shorter && base[start] === text[start]) start++;
    let same = 0;
    while (same < shorter - start && base[base.length - 1 - same] === text[text.length - 1 - same]) same++;
    return [start, base.length - same, text.slice(start, text.length - same)];
  };
  const [from, to, added] = change(mine);
  const [theirFrom, theirTo, theirAdded] = change(theirs);
  const before = from < theirFrom;
  return [
    ...base.slice(0, Math.min(from, theirFrom)),
    ...(before ? [...added, ...base.slice(to, theirFrom)] : []),
    ...theirAdded,
    ...(before ? [] : [...base.slice(theirTo, from), ...added]),
    ...base.slice(Math.max(to, theirTo))
  ].join('');
}

// Back in line, unless something newer is waiting already.
function putBack(sent) {
  if (!unsent) unsent = sent;
  else if (unsent.text === sent.text) unsent.submit = unsent.submit || sent.submit;
}

// The TV's text is no longer the one this edit was made on.
function redo(sent, state) {
  putBack(sent);
  show('ready');
  const landed = tried.find((one) => one.sequence === state.taken);
  if (landed) agreed = landed.text;
  // The field can't change under a word still being composed. The next poll or
  // the end of the word sends this again.
  if (composing) return;
  const text = merge(agreed, unsent.text, state.text);
  setText(text);
  agreed = state.text;
  unsent = {text, submit: unsent.submit};
  tried = [];
  // After a few in a row the next poll goes on, so this can't spin.
  if (++refused < 3) send();
}

// One at a time, always with the newest text. After a failure the next poll
// that gets through sends it again.
async function send() {
  if (sending || !unsent || !session) return;
  const sent = unsent;
  const to = session;
  unsent = null;
  sending = true;
  let state = null;
  let failed = false;
  try {
    ({state} = await ask(location.pathname, {
      method: 'POST',
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({session: to, client, sequence: ++sequence, base: agreed, ...sent})
    }));
  } catch (e) {
    failed = true;
  }
  sending = false;
  sends++;
  if (state && to === session && state.session === session) {
    redo(sent, state);
  } else if (state) {
    take(state, false);
  } else if (to !== session) {
    send();
  } else if (failed) {
    tried.push({sequence, text: sent.text});
    putBack(sent);
    show('lost');
  } else {
    agreed = sent.text;
    tried = [];
    refused = 0;
    show('ready');
    // The TV usually closes the field now.
    if (sent.submit) setTimeout(pollNow, 200);
    send();
  }
}

function edit(submit) {
  if (!session) return;
  const text = field.value;
  if (!submit) {
    // Leaving a word unchanged also ends a composition. Sending then could
    // undo what was typed on the TV meanwhile.
    if (unsent ? unsent.text === text : !sending && text === agreed) return;
  }
  edits++;
  unsent = {text, submit};
  send();
}

let polling = null;
let pollAgain = false;
async function poll() {
  if (polling || document.visibilityState !== 'visible') return;
  const abort = polling = new AbortController();
  const editsBefore = edits;
  const sendsBefore = sends;
  let state = null;
  try {
    ({state} = await ask(location.pathname + '/state', undefined, abort));
  } catch (e) {}
  polling = null;
  if (pollAgain) {
    pollAgain = false;
    poll();
  } else if (sends === sendsBefore) {
    // Otherwise the answer to a send is newer than this one.
    if (state) take(state, edits === editsBefore);
    else show('lost');
  }
}
// A request from before the phone slept may never be answered.
function pollNow() {
  if (document.visibilityState !== 'visible') return;
  if (polling) {
    pollAgain = true;
    polling.abort();
  } else {
    poll();
  }
}

// The TV follows along as the phone types, and waits while its keyboard is
// still turning pinyin into characters.
field.addEventListener('compositionstart', () => { composing = true; });
field.addEventListener('compositionend', () => {
  if (!composing) return;
  composing = false;
  edit(false);
});
field.addEventListener('input', () => { if (!composing) edit(false); });
form.addEventListener('submit', (event) => {
  event.preventDefault();
  field.blur();
  edit(true);
});
const clear = document.getElementById('clear');
// Keeps the focus in the field, and the phone's keyboard up with it.
clear.addEventListener('mousedown', (event) => event.preventDefault());
clear.addEventListener('click', () => {
  dropComposition();
  field.value = '';
  field.focus();
  edit(false);
});

let pressing = false;
let keySequence = 0;
let held = null;
let repeat = null;

// A key that can't go out at once is dropped, and one that isn't answered soon
// is given up: pressed late, it would act on a different screen.
async function press(key) {
  if (pressing || pad.disabled) return;
  pressing = true;
  if (navigator.vibrate) navigator.vibrate(10);
  try {
    const {state} = await ask(location.pathname + '/key', {
      method: 'POST',
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({client, sequence: ++keySequence, key})
    }, undefined, 1000);
    if (state) take(state, false);
  } catch (e) {
    release();
    pollNow();
  }
  pressing = false;
}

function release() {
  clearTimeout(repeat);
  if (held) delete held.dataset.down;
  held = null;
}

for (const key of ['up', 'down', 'left', 'right', 'select', 'back', 'home']) {
  const button = document.getElementById(key);
  let touched = false;
  // Leaves the focus alone: the phone's keyboard neither opens nor closes.
  button.addEventListener('mousedown', (event) => event.preventDefault());
  button.addEventListener('pointerdown', (event) => {
    touched = true;
    if (event.button || pad.disabled) return;
    release();
    held = button;
    button.dataset.down = '';
    button.setPointerCapture(event.pointerId);
    if (['up', 'down', 'left', 'right'].includes(key)) {
      const again = () => {
        repeat = setTimeout(again, 150);
        press(key);
      };
      repeat = setTimeout(again, 400);
    }
    press(key);
  });
  for (const end of ['pointerup', 'pointercancel', 'lostpointercapture']) {
    button.addEventListener(end, () => { if (held === button) release(); });
  }
  // Screen readers and hardware keyboards click without touching, or with a
  // detail of 0. A touch has already been handled, however long it took.
  button.addEventListener('click', (event) => {
    if (!touched || event.detail === 0) press(key);
    touched = false;
  });
}
pad.addEventListener('contextmenu', (event) => event.preventDefault());
window.addEventListener('blur', release);

document.addEventListener('visibilitychange', () => {
  if (document.visibilityState !== 'visible') release();
  pollNow();
});
window.addEventListener('pageshow', pollNow);
window.addEventListener('online', pollNow);
take($start, true);
setInterval(poll, 1000);
</script>
</body></html>
''';
}

/// assets/icons/moonfin_logo.svg, cropped to the drawing.
const _logo =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="200 110 620 620" ><de'
    'fs><linearGradient id="moon" gradientUnits="userSpaceOnUse" x1="302.97'
    '4" y1="208.6414" x2="709.6098" y2="615.2772" ><stop offset="0.1" stop-'
    'color="#AA5CC3" /><stop offset="0.2029" stop-color="#9C62C5" /><stop o'
    'ffset="0.3988" stop-color="#7672CB" /><stop offset="0.6646" stop-color'
    '="#3A8CD4" /><stop offset="0.8944" stop-color="#00A4DC" /></linearGrad'
    'ient></defs><g><path fill="url(#moon)" d="M580.593,137.312c0.236,1.437'
    '-1.764,1.397-2.792,1.682 c-9.692,2.687-20.11,4.17-29.967,7.043c-121.79'
    '1,35.504-202.149,150.49-179.921,278.449 c12.427,71.54,55.048,119.207,1'
    '32.449,97.079c88.146-25.199,99.429-101.063,147.839-164.161 c20.295-26.'
    '453,44.824-49.573,71.482-69.518c4.092-3.062,44.959-31.555,46.91-29.58 '
    'c-4.974,18.877-12.625,36.926-17.711,55.778c-17.376,64.396-23.167,162.3'
    '93,67.715,164.225l-10.013,39.99 c-16.446-7.617-33.575-13.262-51.63-15.'
    '857c-31.725-4.561-68.255-0.546-99.549,6.166 c-81.083,17.391-149.924,71'
    '.416-231.798,89.202c-65.253,14.176-171.515,7.963-199.029-64.993 c-32.8'
    '57-87.123-17.129-196.894,34.796-273.239C329.708,156.173,458.551,108.17'
    '4,580.593,137.312z" /><path fill="#00A4DC" d="M796.599,546.311c-8.783,'
    '22.644-20.315,44.297-34.604,63.909 c-16.913-7.035-35.708-8.954-53.939-'
    '7.959c-101.271,5.523-183.793,95.852-288.454,89.052l14.808,4.677 c94.84'
    '5,28.604,181.214-45.296,270.697-49.677c3.07-0.15,25.483-0.402,25.47,2.'
    '49 c-42.221,42.774-97.662,73.834-156.791,86.189c-120.75,25.23-242.358-'
    '26.603-312.177-126.206l0.484-1.478 c25.284,19.74,57.578,33.429,89.297,'
    '38.703c134.365,22.345,209.318-77.749,329.022-102.394 C719.682,535.531,'
    '757.934,534.758,796.599,546.311z" /></g></svg>';
