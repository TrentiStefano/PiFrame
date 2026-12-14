import type { PiCapabilities } from './piCommands.js';

// A temporary --no-session worker cannot tell us the selected session's thinking
// levels. Dispatcher queries the live worker for those when requested.
export function installationCapabilities(version: string, supported: boolean): PiCapabilities {
  return {
    version,
    supported,
    modes: ['rpc'],
    features: supported ? ['thinking', 'tools', 'compaction', 'subagents'] : ['thinking', 'tools', 'compaction'],
    thinkingLevels: ['none', 'low', 'medium', 'high']
  };
}
