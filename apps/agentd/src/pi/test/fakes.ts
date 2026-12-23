// Shared helpers for the Pi module tests. They read values whose shape a test checks at run time, without
// asserting a type: a missing or non-object step yields undefined, so the assertion that follows fails.

/** Reads a nested field of a value; a missing or non-object step yields undefined. */
export function at(value: unknown, ...path: string[]): unknown {
  let current: unknown = value;
  for (const key of path) {
    if (typeof current !== 'object' || current === null) return undefined;
    current = Reflect.get(current, key);
  }
  return current;
}

/**
 * A worker's `on` and tool registry for tests that try one definition after another: every call is made in a run
 * of its own, so the repair bound of one run (SurfaceRepair.test.ts) does not refuse it.
 */
export function eachCallInItsOwnRun<T extends { execute(...args: never[]): unknown }>(
  registered: Map<string, T>
) {
  const starts: ((event: object) => unknown)[] = [];
  return {
    on(name: string, handler: (event: object) => unknown) {
      if (name === 'before_agent_start') starts.push(handler);
    },
    registerTool(tool: T & { name: string }) {
      const execute = (...args: never[]) => {
        for (const start of starts) start({});
        return tool.execute(...args);
      };
      registered.set(tool.name, { ...tool, execute });
    }
  };
}
