// A canvas visual with every kind of local interaction: its own data colour, a press, a key, the wheel, an animation
// and a resize, each visible as a colour.
let canvas, context, size, ratio, theme, colour;
let step = 0;
const draw = () => {
  context.setTransform(ratio, 0, 0, ratio, 0, 0);
  context.fillStyle = theme.background;
  context.fillRect(0, 0, size.width, size.height);
  context.fillStyle = colour;
  context.fillRect(0, 0, 200, 200);
  context.fillStyle = '#ff00ff';
  context.fillRect(size.width - 20, 0, 20, 200);
  context.fillStyle = theme.accent;
  context.fillRect(step % Math.max(1, size.width - 20), 220, 20, 20);
};
const fit = () => {
  canvas.width = Math.round(size.width * ratio);
  canvas.height = Math.round(size.height * ratio);
  draw();
};
onmessage = ({ data: message }) => {
  if (message.type === 'start') {
    ({ canvas, theme } = message);
    ratio = message.pixelRatio;
    size = message;
    colour = message.data.colour;
    context = canvas.getContext('2d');
    fit();
    setInterval(() => {
      step += 17;
      draw();
    }, 50);
    postMessage({ type: 'ready', wheel: true });
    return;
  }
  if (message.type === 'resize') {
    size = message;
    ratio = message.pixelRatio;
    return fit();
  }
  if (message.type === 'pointer' && message.phase === 'down') colour = '#00ff00';
  if (message.type === 'key' && message.phase === 'down' && message.key === 'b') colour = '#0000ff';
  if (message.type === 'wheel') colour = '#ffff00';
  draw();
};
