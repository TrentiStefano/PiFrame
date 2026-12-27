// A lit box drawn by Three.js; a press turns it.
let renderer, scene, camera, box;
onmessage = ({ data: message }) => {
  if (message.type === 'start') {
    renderer = new THREE.WebGLRenderer({ canvas: message.canvas });
    renderer.setSize(message.width, message.height, false);
    scene = new THREE.Scene();
    scene.background = new THREE.Color(message.theme.background);
    camera = new THREE.PerspectiveCamera(50, message.width / message.height, 0.1, 100);
    camera.position.z = 3;
    box = new THREE.Mesh(new THREE.BoxGeometry(1, 1, 1), new THREE.MeshNormalMaterial());
    box.rotation.set(0.5, 0.5, 0);
    scene.add(box);
    renderer.render(scene, camera);
    postMessage({ type: 'ready' });
  } else if (message.type === 'pointer' && message.phase === 'down') {
    box.rotation.y += 0.8;
    renderer.render(scene, camera);
  }
};
