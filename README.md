# grammar-helper

A macOS menu bar app that rewrites the text you are typing, in any app.

- **⌃⌥G** fixes the grammar.
- **⌃⌥S** shows a list of styles, then rewrites the text in the one you pick (mouse, number key, or arrows and Return).

It rewrites the selected text, or the whole input if nothing is selected.

## Setup

1. Install and sign in to at least one of the CLIs: `grok login`, `claude` or `codex login`.
2. Run `scripts/build-app.sh`, then open `build/Grammar Helper.app`.
3. Let it edit text in other apps, in System Settings → Privacy & Security:
   - **macOS 27.3 and later:** open **System & App Protection Override** (not Accessibility, which only lists tools such
     as screen readers). Click **+**, pick Grammar Helper, then **Choose Apps** and select the apps you write in.
     **Override System Protections** covers every app, but lets Grammar Helper control your whole Mac.
   - **Earlier versions:** turn it on under **Accessibility**.

The build has no developer certificate, so macOS treats each rebuild as a new app. After rebuilding, remove the old
entry from that list and allow the app again.

## Models

Choose one in the menu bar. All of them use your subscription sign-in; API keys are removed from their environment.

- **Grok 4.6** (default): faster than 4.7, but can miss mistakes, mostly in longer texts.
- **Grok 4.7**: slower, more thorough.
- **Claude Sonnet**
- **Codex (GPT-6-Luna)**: runs through Codex with your ChatGPT sign-in.

**Grok Fast Mode** applies to both Grok models and is on by default. It falls back to standard speed if your plan
refuses it.

This is for personal use: the providers' terms don't allow offering subscription sign-in to other people through an app.

## Limits

- Password inputs, terminals and Finder are skipped.
- Bold text, links and mentions become plain text.
- If you keep typing or switch apps while it works, your text is left alone and the new version goes to the clipboard.

## Development

```bash
swift test                              # unit tests
LIVE=1 swift test --filter LiveTests    # calls the real models
echo "i has a question" | .build/debug/GrammarHelper --rewrite grammar grok
```
