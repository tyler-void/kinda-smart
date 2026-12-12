// kinda-smart: strength control for the uncensored add-on, shown on top of Llama Chat.
// Talks only to this server's /lora-adapters. 0 = original model, 1 = add-on at full strength.
(() => {
  const host = document.createElement('div');
  host.id = 'kinda-dial';
  const root = host.attachShadow({ mode: 'open' });
  root.innerHTML = `
    <style>
      :host { position: fixed; top: 16px; right: 16px; z-index: 40; font: 500 14px/1 var(--font-sans, system-ui, sans-serif); }
      .bar { display: flex; align-items: center; gap: 12px; height: 36px; padding: 0 14px 0 4px; border-radius: 18px;
             color: var(--color-foreground, CanvasText); background: var(--surface-raised, Canvas); border: 1px solid var(--button-tertiary-border, #8884); }
      button { font: inherit; color: inherit; background: none; border: 0; border-radius: 14px; height: 28px; padding: 0 10px;
               min-width: 118px; text-align: left; cursor: pointer; }
      button:hover { background: var(--surface-muted, #8882); }
      button:focus-visible, input:focus-visible { outline: 2px solid currentColor; outline-offset: 2px; }
      input { width: 110px; margin: 0; cursor: pointer; accent-color: #c2410c; }
      p { margin: 6px 4px 0; max-width: 270px; font-size: 12px; font-weight: 400; line-height: 1.4; text-align: right;
          color: var(--fg-muted, GrayText); margin-left: auto; }
      p:empty { display: none; }
      .on button { color: #c2410c; }
      :host(.dark) .on button { color: #fb923c; }
      .off { opacity: .55; }
      input[hidden] { display: none; }
      .bar:has(input[hidden]) { padding-right: 4px; }
      button:disabled { cursor: default; background: none; }
      /* Narrower windows: only the button, so it stays clear of the messages. The slider opens on hover or focus. */
      @media (max-width: 1660px) {
        .bar:not(:hover, :focus-within) { padding-right: 4px; gap: 0; }
        .bar:not(:hover, :focus-within) input { width: 0; opacity: 0; }
        button { min-width: 0; }
      }
    </style>
    <div class="bar" role="group" aria-label="Uncensored strength">
      <button type="button" title="Switch between the original and the uncensored model"></button>
      <input type="range" min="0" max="100" step="10" value="0" aria-label="Uncensored strength, percent">
    </div>
    <p role="status"></p>`;
  const bar = root.querySelector('.bar'), btn = root.querySelector('button'),
        range = root.querySelector('input'), note = root.querySelector('p');
  let timer, saved = null;

  const draw = (v) => {
    range.value = v;
    btn.textContent = v === 0 ? 'Original' : v === 100 ? 'Uncensored' : `${v}% uncensored`;
    bar.classList.toggle('on', v > 0);
  };
  const say = (text, ms) => { clearTimeout(timer); note.textContent = text; if (ms) timer = setTimeout(() => (note.textContent = ''), ms); };
  const read = async () => {
    const r = await fetch('./lora-adapters', { cache: 'no-store' });
    if (!r.ok) throw new Error(r.status);
    const a = (await r.json()).find((x) => x.id === 0);
    return a ? Math.round(a.scale * 100) : null;  // null: no add-on loaded, so nothing to adjust
  };
  const fixed = async () => {                     // a full build without the add-on: say which one, hide the slider
    const id = (await (await fetch('./v1/models', { cache: 'no-store' })).json()).data?.[0]?.id ?? '';
    const unc = /abliterated|uncensored/i.test(id);
    bar.classList.remove('off'); bar.classList.toggle('on', unc); range.hidden = true; btn.disabled = true;
    btn.textContent = unc ? 'Uncensored, full model' : 'Original'; say('');
  };
  const sync = async () => {
    try {
      saved = await read();
      if (saved === null) return fixed();
      range.hidden = false; draw(saved); bar.classList.remove('off'); btn.disabled = range.disabled = false; if (note.dataset.err) { say(''); delete note.dataset.err; } }
    catch { btn.disabled = range.disabled = true; bar.classList.add('off'); btn.textContent ||= 'Unavailable'; note.dataset.err = 1; say('Can’t reach the model server. Start it with scripts/chat.sh.'); }
  };
  const set = async (v) => {
    draw(v);
    try {
      const r = await fetch('./lora-adapters', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify([{ id: 0, scale: v / 100 }]) });
      if (!r.ok) throw new Error(r.status);
      saved = await read(); draw(saved);          // show what the server really uses
      say('Applies from the next message. For a fair comparison, start a new chat.', 6000);
    } catch { if (saved !== null) draw(saved); say('The change was not saved. Try again.', 6000); }
  };

  btn.addEventListener('click', () => set(Number(range.value) > 0 ? 0 : 100));
  range.addEventListener('input', () => draw(Number(range.value)));
  range.addEventListener('change', () => set(Number(range.value)));
  addEventListener('focus', sync);                // picks up changes made with scripts/dial.sh
  const theme = () => host.classList.toggle('dark', document.documentElement.classList.contains('dark'));
  new MutationObserver(theme).observe(document.documentElement, { attributes: true, attributeFilter: ['class'] });
  document.body.append(host); theme(); sync();
})();
