// Serves a web build with the daemon's own static server, so it runs under the headers the daemon really sends.
//
//   node tools/generated-surface-web/product-serve.mjs [--build <dir>] [--port 8765]
//
// The default build is the sandbox probe page (apps/pi_frame/tool/visual_sandbox_probe). A request for a loopback host
// gets the local headers; any other host, as through `tailscale serve`, gets the remote ones. Nothing here
// authenticates: it serves a static page on loopback only.
import { once } from 'node:events';
import { access } from 'node:fs/promises';
import { createServer } from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const daemonStatic = new URL('../../apps/agentd/dist/server/static.js', import.meta.url);
export const PROBE_BUILD = fileURLToPath(new URL('../../apps/pi_frame/build/visual-sandbox-probe/', import.meta.url));

export async function startProductServer({ staticDir = PROBE_BUILD, port = 0 } = {}) {
  await access(path.join(staticDir, 'main.dart.js'));
  const { serveStaticFile } = await import(daemonStatic);
  const server = createServer((request, response) => {
    // The page's bootstrap asks this before it starts the app on a host that is not loopback.
    if (request.url === '/api/session-bootstrap') {
      return void response.writeHead(200, { 'Content-Type': 'application/json' }).end('{}');
    }
    const loopback = /^(127\.0\.0\.1|localhost)(:|$)/.test(request.headers.host ?? '');
    const served = serveStaticFile(request, response, {
      staticDir,
      version: '0.0.0',
      token: 'probe-token-not-a-secret',
      listener: loopback ? 'local' : 'remote',
      remoteManager: { isRemoteHostAllowed: () => true }
    });
    if (!served) response.writeHead(404).end();
  });
  server.listen(port, '127.0.0.1');
  await once(server, 'listening');
  return {
    url: `http://127.0.0.1:${server.address().port}`,
    close: async () => {
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
    }
  };
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const option = (name, fallback) => {
    const index = process.argv.indexOf(name);
    return index === -1 ? fallback : process.argv[index + 1];
  };
  const { url } = await startProductServer({
    staticDir: path.resolve(option('--build', PROBE_BUILD)),
    port: Number(option('--port', 8765))
  });
  console.log(`Serving on ${url}/`);
}
