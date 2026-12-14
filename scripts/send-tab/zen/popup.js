const status = document.querySelector('#status');
const send = document.querySelector('#send');
const list = document.querySelector('#inbox');
async function call(action, fields = {}) {
  const reply = await browser.runtime.sendNativeMessage('app.poyolu.sendtab', {action, ...fields});
  if (reply.error) throw new Error(reply.error);
  return reply;
}
function regularURL(value) {
  try {
    const url = new URL(value);
    return /^https?:$/.test(url.protocol) && !url.username && !url.password;
  } catch (_) { return false; }
}
async function refresh() {
  const {links} = await call('inbox');
  list.replaceChildren();
  if (!links.length) list.append(document.createTextNode('No links yet.'));
  for (const link of links) {
    if (!regularURL(link.url)) continue;
    const row = document.createElement('li');
    const open = document.createElement('button');
    open.type = 'button';
    open.textContent = link.title || link.url;
    open.title = link.url;
    open.addEventListener('click', async () => {
      open.disabled = true;
      try {
        // Dismiss only after Zen has created the tab. Open in background so
        // the popup remains alive through the native acknowledgement.
        await browser.tabs.create({url: link.url, active: false});
        await call('dismiss', {id: link.id});
        await refresh();
        status.textContent = 'Opened in a new tab.';
      } catch (error) {
        status.textContent = error.message;
        open.disabled = false;
      }
    });
    const discard = document.createElement('button');
    discard.type = 'button';
    discard.textContent = 'Dismiss';
    discard.addEventListener('click', async () => {
      try { await call('dismiss', {id: link.id}); await refresh(); }
      catch (error) { status.textContent = error.message; }
    });
    row.append(open, discard);
    list.append(row);
  }
}
send.addEventListener('click', async () => {
  send.disabled = true;
  try {
    const [tab] = await browser.tabs.query({active: true, currentWindow: true});
    if (!tab || tab.incognito || !regularURL(tab.url)) throw new Error('Open a normal web tab first.');
    await call('send', {url: tab.url, title: tab.title || ''});
    status.textContent = 'Available next time you open Poyolu.';
  } catch (error) { status.textContent = error.message; }
  finally { send.disabled = false; }
});
refresh().catch(error => { status.textContent = error.message; });
