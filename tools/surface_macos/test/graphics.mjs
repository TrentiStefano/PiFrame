// Where the memory of a visual's textures is counted, second by second, without a supervisor to stop it.
import os from 'node:os';
import { PRODUCT } from './layers.mjs';
import { open, sleep, worker } from './host.mjs';

const mb = (bytes) => Math.round(bytes / 2 ** 20);
const source = worker(`const g = data.canvas.getContext('webgl');
  if (!g) return postMessage('no-webgl');
  const p = new Uint8Array(4096 * 4096 * 4).fill(9);
  const hold = [];
  const take = () => {
    const x = g.createTexture();
    g.bindTexture(g.TEXTURE_2D, x);
    g.texImage2D(g.TEXTURE_2D, 0, g.RGBA, 4096, 4096, 0, g.RGBA, g.UNSIGNED_BYTE, p);
    g.finish();
    hold.push(x);
    postMessage(hold.length + ' textures, error ' + g.getError() + ', lost ' + g.isContextLost());
    if (hold.length < 24) setTimeout(take, 200);
  };
  take();`);
const host = open('canvas', source, { layers: PRODUCT });
const { pid, gpu } = await host.start();
console.log(`web ${pid}, graphics ${gpu}`);
for (let second = 0; second < 16; second++) {
  await sleep(1000);
  const used = await host.ask({ do: 'usage' }, 'usage', 3000);
  console.log(
    `${second + 1} s: web ${used ? mb(used.web) : '?'} MiB, graphics ${used ? mb(used.gpu) : '?'} MiB, free ${mb(os.freemem())} MiB; ${host.messages().at(-1) ?? 'silent'}`
  );
}
await host.close();
