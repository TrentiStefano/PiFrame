// Bars scaled by D3; a press reverses them.
let context, theme, values, size;
const draw = () => {
  const x = d3.scaleBand(d3.range(values.length), [20, size.width - 20]).padding(0.2);
  const y = d3.scaleLinear([0, d3.max(values)], [size.height - 20, 20]);
  context.fillStyle = theme.background;
  context.fillRect(0, 0, size.width, size.height);
  values.forEach((value, index) => {
    context.fillStyle = d3.schemeCategory10[index];
    context.fillRect(x(index), y(value), x.bandwidth(), size.height - 20 - y(value));
  });
};
onmessage = ({ data: message }) => {
  if (message.type === 'start') {
    theme = message.theme;
    size = message;
    values = message.data.values;
    message.canvas.width = size.width;
    message.canvas.height = size.height;
    context = message.canvas.getContext('2d');
    draw();
    postMessage({ type: 'ready' });
  } else if (message.type === 'pointer' && message.phase === 'down') {
    values = [...values].reverse();
    draw();
  }
};
