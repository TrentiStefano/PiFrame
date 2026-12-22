# Model input of generated surfaces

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

## Results

| Format | All 14 requests, without | with | Last request's messages, without | with |
| :--- | ---: | ---: | ---: | ---: |
| OpenAI-compatible (as local servers use) | 1,406,115 | 1,333,485 (-5.2%) | 36,537 | 18,144 (-50%) |
| Anthropic messages | 1,388,568 | 1,324,434 (-4.6%) | 31,049 | 14,360 (-54%) |
| Anthropic messages, signed thinking | 1,397,430 | 1,397,430 (0%) | 32,167 | 32,167 |

- Tool declarations are about 77,900 bytes of every request, more than all the messages here. The `ui_render` and
  `ui_update` schemas make up most of it; `ui_inspect` adds under 800 bytes. Summaries do not touch declarations.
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
