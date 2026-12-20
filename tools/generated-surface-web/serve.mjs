import { createServer } from 'node:http';
import { access, readFile } from 'node:fs/promises';
import { once } from 'node:events';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const build = fileURLToPath(new URL('../../apps/pi_frame/build/generated-surface-web/', import.meta.url));
const entryAssets = new Map([
  ['/', fileURLToPath(new URL('./index.html', import.meta.url))],
  ['/manifest.json', fileURLToPath(new URL('./manifest.json', import.meta.url))]
]);
const contentTypes = new Map([
  ['.html', 'text/html; charset=utf-8'],
  ['.js', 'text/javascript; charset=utf-8'],
  ['.json', 'application/json'],
  ['.wasm', 'application/wasm'],
  ['.png', 'image/png']
]);

export async function startServer() {
  await access(path.join(build, 'main.dart.js'));
  const server = createServer(async (request, response) => {
    try {
      const pathname = new URL(request.url, 'http://localhost').pathname;
      const asset = path.resolve(build, '.' + pathname);
      if (pathname !== '/' && !asset.startsWith(build)) {
        response.writeHead(404).end();
        return;
      }
      const filename = entryAssets.get(pathname) || asset;
      const body = await readFile(filename);
      response
        .writeHead(200, {
          'Content-Type': contentTypes.get(path.extname(filename)) || 'application/octet-stream',
          'Cache-Control': 'no-store'
        })
        .end(body);
    } catch {
      response.writeHead(404).end();
    }
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  return { server, url: `http://127.0.0.1:${server.address().port}/` };
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const { url } = await startServer();
  console.log(`Generated surface web prototype: ${url}`);
}
