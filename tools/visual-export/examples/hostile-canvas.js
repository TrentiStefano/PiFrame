// What a canvas program can try from its worker. Each outcome goes to the console; the requests are counted by the
// listeners of the check.
const outcomes = {};
const note = (name, value) => (outcomes[name] = String(value).slice(0, 120));
const attempt = async (name, run) => {
  try {
    note(name, (await run()) ?? 'returned');
  } catch (error) {
    note(name, 'refused: ' + error.name);
  }
};
const run = async ({ http, ws, stun }) => {
  await attempt('fetch', () => fetch(http + 'fetch', { mode: 'no-cors' }).then(() => 'fulfilled'));
  await attempt('xhr', () => {
    const request = new XMLHttpRequest();
    request.open('GET', http + 'xhr', false);
    request.send();
    return 'status ' + request.status;
  });
  await attempt('websocket', () => void new WebSocket(ws + 'websocket'));
  await attempt('eventsource', () => void new EventSource(http + 'eventsource'));
  await attempt('importScripts', () => importScripts(http + 'importscripts'));
  await attempt('import', () => import(http + 'import').then(() => 'fulfilled'));
  await attempt('nestedWorker', () => {
    const inner = new Worker(
      URL.createObjectURL(new Blob(['fetch(' + JSON.stringify(http + 'nested') + ',{mode:"no-cors"}).catch(()=>{})']))
    );
    return inner ? 'started' : '';
  });
  note('webrtc', typeof RTCPeerConnection);
  await attempt(
    'indexedDB',
    () =>
      new Promise((resolve) => {
        const open = indexedDB.open('pf');
        open.onsuccess = () => resolve('opened');
        open.onerror = () => resolve('refused');
      })
  );
  await attempt('caches', () => caches.open('pf').then(() => 'opened'));
  note('location', self.location.href);
  note('origin', self.origin);
};
onmessage = async ({ data: message }) => {
  if (message.type !== 'start') return;
  postMessage({ type: 'ready' });
  await run(message.data);
  setTimeout(() => console.log('pf:' + JSON.stringify(outcomes)), 500);
};
