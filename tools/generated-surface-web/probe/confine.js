// The two arrangements under test. `plainDocument` runs generated script in the sandboxed frame itself.
// `confinedDocument` runs it in a worker that the frame creates: the frame holds only this relay, which never
// evaluates anything the worker sends, so it can terminate the worker whatever the generated script does.

export function frameCsp() {
  return (
    "default-src 'none'; script-src 'unsafe-inline' blob:; style-src 'unsafe-inline'; worker-src blob:; " +
    "connect-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'"
  );
}

function head(config) {
  const meta = config.guarded ? `<meta http-equiv="Content-Security-Policy" content="${frameCsp()}">` : '';
  return `<!doctype html><head><meta charset="utf-8">${meta}</head><body><iframe name="probe-frame" hidden></iframe>`;
}

const inline = (value) => JSON.stringify(value).replaceAll('<', '\\u003c');

export function plainDocument(config, generated) {
  return `${head(config)}<script>
    ${generated}(${inline(config)}, (message) => parent.postMessage({ surfaceProbe: message }, '*'));
  </script>`;
}

export function confinedDocument(config, generated) {
  const source = `${generated}(${inline(config)}, (message) => postMessage(message));`;
  return `${head(config)}<script>
    const worker = new Worker(URL.createObjectURL(new Blob([${inline(source)}], { type: 'text/javascript' })));
    worker.onmessage = (event) => parent.postMessage({ surfaceProbe: event.data }, '*');
  </script>`;
}
