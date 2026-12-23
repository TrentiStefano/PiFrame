// An external script, so that the stage runs under the daemon's policy without relying on inline allowances.
import { placeSecrets, runProbes, runSingleProbes } from './stage.js';
import { runawayCases } from './runaway.js';

const parameters = new URLSearchParams(location.search);
const config = JSON.parse(parameters.get('config'));
config.base = location.origin;
const placed = placeSecrets(`marker-${config.run}`);
window.surfaceStage = {
  run: async (context) => {
    await placed;
    return runProbes(config, context);
  },
  runSingle: () => runSingleProbes(config),
  runaway: (name) => runawayCases[name]()
};
if (window.parent !== window) window.parent.postMessage({ stage: 'ready' }, location.origin);
