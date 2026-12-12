# QuickPrompt

Run reusable AI prompts on selected text anywhere in Omarchy, stream the answer in a native overlay, refine it in place, and paste it back into the active window.

QuickPrompt uses the coding agents you already have installed and signed into in Omarchy (`omarchy-default-agent`), so there are no separate API keys to configure. It follows your active Omarchy theme, font, corner radius, and animation settings live.

![QuickPrompt picker overlay](preview.png)

## What you get

- A compact single-column Raycast-style command bar (`740x480`, expanding smoothly to `760x560` for streaming results and the prompt editor) with fuzzy search, header selection pill, collapsible context/template drawers (`Ctrl+O` / `Ctrl+I`), and a keyboard-navigable `Actions` popover (`Ctrl+K`).
- Seven starter prompts ready out of the box: Translate, Fix Grammar, Make Concise, Make It a Tweet, Explain Simply, Change Tone, and Ask Anything.
- Inline dropdown placeholders in the picker. Pressing `Enter` runs immediately with your last choice, and pressing `Tab` opens the searchable dropdown in place so you can pick a language or tone and run in one step.
- Live streaming Markdown output capped at a readable 640px measure (headings, lists, blockquotes, tables, fenced code blocks, and inline formatting), with natural RTL paragraph flow for Persian and Arabic, an optional `Ctrl+O` original text preview, copy as formatted Markdown or plain unformatted text, and an inline refinement field for follow-up tweaks before pasting.
- An in-overlay prompt editor (`Ctrl+N` / `Ctrl+E`) to create, edit, and delete prompts, pick any installed Omarchy agent, and choose from models loaded dynamically for that agent.
- A persistent background worker that keeps ACP-capable agents (`agy`, `opencode`, `copilot`) warm between runs while isolating each prompt in a fresh session, with restricted streaming one-shot adapters for `claude`, `codex`, `pi`, and `local`.

## Install

Requires Omarchy with Quickshell plugin support, Python 3.12+, `wl-clipboard`, and at least one coding agent configured in Omarchy.

Find QuickPrompt on the [Omarchy plugin marketplace](https://plugins.omarchy.org/), or install it directly from GitHub:

```sh
omarchy plugin add https://github.com/devmarkpro/omarchy-quickprompt.git --enable
```

If you prefer not to keep an icon in the bar, you can remove the bar widget and keep the plugin enabled under `plugins` in `~/.config/omarchy/shell.json`. The overlay and background service still load on demand.

## Keybindings

Add a Hyprland binding in `~/.config/hypr/bindings.lua` to summon the picker (`Super+Alt+P` does not clash with default Omarchy bindings):

```lua
o.bind("SUPER + ALT + P", "QuickPrompt", { panel = "io.github.devmarkpro.quickprompt" })
```

You can also bind any individual prompt globally so selecting text and pressing that shortcut skips the picker and runs the prompt right away:

- **From QuickPrompt's editor (recommended):** press `Ctrl+E` on any prompt, click **Record** (or type a combo such as `Super+Alt+G`) in the **Global shortcut** field, and save. QuickPrompt writes `~/.config/omarchy/quickprompt/bindings.lua`, links it once from `~/.config/hypr/bindings.lua` with a guarded `dofile(...)` line, and reloads Hyprland automatically (rolling back if Hyprland reports a config error).
- **Or manually in `~/.config/hypr/bindings.lua`:**

```lua
o.bind("SUPER + ALT + G", "Fix Grammar", "omarchy-shell shell summon io.github.devmarkpro.quickprompt '{\"promptId\":\"fix-grammar\"}'")
```

The prompt editor also has a copy-keybind button in its header that puts the `o.bind(...)` snippet for that prompt on your clipboard.

### Overlay shortcuts

| Context | Key | Action |
| --- | --- | --- |
| Picker | `Up` / `Down` or `Ctrl+J` | Move selection |
| Picker | `Enter` | Run highlighted prompt |
| Picker | `1`–`9` (empty search) or `Alt+1`–`9` / `Ctrl+1`–`9` | Quick-run the 1st–9th prompt in the list |
| Picker | `Tab` | Change inline dropdown option (language, tone) and run |
| Picker | `Ctrl+K` | Open Actions popover |
| Picker | `Ctrl+O` / `Ctrl+I` | Toggle selection/clipboard preview or prompt template inspection |
| Picker | `Ctrl+Tab` | Switch context between primary selection and clipboard |
| Picker | `Ctrl+N` / `Ctrl+E` / `Delete` | New, edit, or delete prompt |
| Result | `Enter` (empty refine field) | Paste into previous window (or copy when paste is unsafe) |
| Result | `Enter` (with text) | Send a follow-up refinement to the active session |
| Result | `Shift+Enter` or `Ctrl+C` | Copy formatted Markdown to clipboard and close |
| Result | `Ctrl+Shift+C` | Copy unformatted plain text to clipboard and close |
| Result | `Ctrl+K` | Open Actions popover |
| Result | `Ctrl+R` | Regenerate |
| Result | `Ctrl+O` | Toggle original selection comparison |
| Studio | `Tab` / `Shift+Tab` | Move focus across every field, dropdown, toggle, and button |
| Studio | `Ctrl+S` or `Ctrl+Enter` | Save prompt |
| Anywhere | `Esc` | Close dropdown -> cancel stream -> clear field -> go back -> close |

## Placeholders

Placeholders live directly in the prompt template, so creating a prompt with options needs no extra form fields:

- `{selection}` inserts the text selected before summoning (falls back to clipboard if primary selection is empty, or opens an input box if both are empty).
- `{clipboard}` inserts the current clipboard text.
- `{name}` prompts for free-text input before running (for example, `{instruction}`).
- `{name:Option 1|Option 2|Option 3}` renders an inline searchable dropdown in the picker and remembers your last choice per prompt (for example, `{language:English|Spanish|French|German|Persian}`).

## Agents, warm sessions, and paste safety

- Each prompt defaults to whatever agent is active in `omarchy-default-agent` and updates automatically when you switch defaults. You can also pin a specific agent and model per prompt.
- For `agy`, `opencode`, and `copilot`, `worker/runner.py` keeps an ACP server warm in the background (`--include-default-customizations=false --sandbox` on `agy`, deny-all tool permissions on `opencode`, and `--available-tools "" --disable-builtin-mcps` on `copilot`) and creates a fresh `session/new` per run so past prompts never bleed into new ones. Idle warm servers stop after 20 minutes.
- Every adapter passes prompt and captured text over stdin or JSON-RPC stdio (never CLI arguments), enforces text-only tool restrictions (read-only sandbox with shell/MCP tools disabled on `codex`, `--no-tools --no-mcp --no-extensions` on `pi`/`local`, `--tools "" --strict-mcp-config --permission-mode dontAsk` on `claude`, and automatic denial of ACP tool permission requests), and drains stdout and stderr concurrently with output caps and a 180-second deadline.
- Model lists are cached in `~/.cache/omarchy/quickprompt/models.json` so the editor opens without blocking, then refreshed in the background.
- On paste, QuickPrompt closes the overlay, waits for the recorded Hyprland window address to regain focus (up to 300 ms), and then dispatches `o.universal_paste`. If focus does not return, it keeps the output on the clipboard and sends a notification.
- When context came from clipboard fallback rather than a primary selection, or when pasting multi-line text into a terminal window, `Enter` defaults to Copy (and trims trailing newlines for terminals) so you do not overwrite unrelated content or run unintended shell commands.

## Data locations

- User prompts, shortcuts, and remembered choices: `~/.config/omarchy/quickprompt/prompts.json` (seeded from `defaults/prompts.json` on first run)
- Generated per-prompt Hyprland shortcuts: `~/.config/omarchy/quickprompt/bindings.lua` (loaded via a guarded `dofile(...)` line in `~/.config/hypr/bindings.lua` once you assign a shortcut)
- Cached model lists and isolated worker working directory: `~/.cache/omarchy/quickprompt/`

## Removal

Remove the plugin and disable its bar widget:

```sh
omarchy plugin remove io.github.devmarkpro.quickprompt
```

Then delete any `io.github.devmarkpro.quickprompt` keybindings you added to `~/.config/hypr/bindings.lua`. If you also want to delete your saved prompts and cached model lists:

```sh
rm -rf ~/.config/omarchy/quickprompt ~/.cache/omarchy/quickprompt
```

## Development

```sh
omarchy plugin validate .
python3 tests/test_quickprompt.py -v
omarchy agent look plugin .
```

## License

MIT. See [LICENSE](LICENSE).
