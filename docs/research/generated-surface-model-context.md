# Model input of generated surfaces

No live model took part in these measurements. Real models do draw from the short declarations
([readiness](generated-surface-readiness.md#models)); whether as often as from the full schema is not known.

Measured for #323 with `node tools/scripts/measure-surface-context.mjs` (see
[verification](../pr-verification.md)), Pi 1.11.0, on Windows.

## Method

The installed Pi runs PiFrame's managed extension against a loopback model server that records every request body.
One scripted conversation of eight user turns calls `ui_examples`, draws a 100-row table, regenerates it, patches
its title, reads it with `ui_inspect` and regenerates it again. It runs once with the summaries and once with the
same extension whose context hook is not registered. Keys are dummies and no hosted provider was called: the
"hosted" case is the Anthropic messages request format, not a live API.

Bytes are the UTF-8 size of the HTTP request body, tool calls, arguments and declarations included. Tokens are not
reported: no tokenizer or provider count was available.

The hook is Pi's `context_with_system` event (`docs/extensions.md` of Pi 1.11.0, available from 0.87.0). Unlike
`context`, it sends the returned messages as they are, so Pi's mid-conversation system messages stay in place.

## Tool declarations

The `ui_*` declarations (name, description and parameters, as JSON characters) are sent with every request,
whether or not a surface is ever drawn.

| Tool | With the full schema declared | Now |
| :--- | ---: | ---: |
| `ui_render`, parameters | 23,956 | 3,628 |
| `ui_update`, parameters | 47,744 | 719 |
| All four `ui_*` declarations | 74,448 | 7,232 |

In the whole request, Pi's own tools included, declarations went from about 77,900 to about 10,800 bytes.

The full schema is replaced by a listing of every component's fields, types and allowed values, generated from the
schema, so a new component appears in it and counts against the 12,000-character test budget. Naming the components
alone would have been smaller still, but `ui_examples` shows only 25 of the 37 components, so a model would have had
to guess the fields of the other 12 or spend a call, whose result stays in the context, before drawing. The listing
omits string patterns for non-blank text and control characters and the tree rules of single components;
`execute` enforces them and its refusal says what to change. Pi validates arguments against the declaration only, so
it no longer converts a number sent as a string inside a component; the call is refused with the expected type.

## Results

| Format | All 14 requests, without | with | Last request's messages, without | with |
| :--- | ---: | ---: | ---: | ---: |
| OpenAI-compatible (as local servers use) | 466,883 | 394,253 (-15.6%) | 36,537 | 18,144 (-50%) |
| Anthropic messages | 449,728 | 385,594 (-14.3%) | 31,049 | 14,360 (-54%) |
| Anthropic messages, signed thinking | 458,590 | 458,590 (0%) | 32,167 | 32,167 |

- Summaries do not touch declarations; `ui_inspect` adds under 800 bytes to them.
- With summaries, 2 of the 13 follow-up requests changed earlier messages, each at the first request of a new turn
  after a definition was replaced. The others kept the previous request's messages as their prefix, as all requests
  did without summaries. A prompt cache reads the messages from the changed one onwards again at those two points.
  Whether the smaller prefix repays that depends on the provider's cache pricing and on how long the session goes on.

## Limits

- Only replaced definitions shrink. A surface drawn once, and the latest complete definition of each surface, go out
  whole on every request, so a model can call `ui_update` without reading first. Whether real models would do as
  well from a summary and `ui_inspect` has not been tested.
- A patch (`data` or `components`) keeps the definition it changes, and itself, in the request.
- Anthropic models with preserved thinking check that nothing before a thinking block changed
  ([prefix checks](https://platform.claude.com/docs/en/build-with-claude/preserved-thinking/prefix-checks)). The
  hook therefore changes nothing before a signed thinking block, on any API except OpenAI-compatible chat, so with a
  thinking Claude model it usually saves nothing. Bedrock, Google and OpenAI Responses follow the same rule without
  having been measured.
- The scripted model never decides anything: tool choice, answer quality and whether a model uses `ui_inspect` when
  it should are not measured.

## Fallback

On Pi older than 0.87.0 the event does not exist and on any error the hook returns nothing: the full context goes
out. Pi's recorded history is read, never written, so `ui_inspect` and `ui_update` work from the same data either way.
