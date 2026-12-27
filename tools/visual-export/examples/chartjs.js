// A Chart.js bar chart; a press changes its data.
let chart;
onmessage = ({ data: message }) => {
  if (message.type === 'start') {
    message.canvas.width = message.width;
    message.canvas.height = message.height;
    chart = new Chart(message.canvas, {
      type: 'bar',
      data: {
        labels: ['a', 'b', 'c'],
        datasets: [{ label: 'Queue', data: message.data.values, backgroundColor: message.theme.accent }]
      },
      options: { animation: false, responsive: false, color: message.theme.text }
    });
    postMessage({ type: 'ready' });
  } else if (message.type === 'pointer' && message.phase === 'down') {
    chart.data.datasets[0].data.reverse();
    chart.update('none');
  }
};
