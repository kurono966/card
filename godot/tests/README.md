# Refactor regression checks

Run from the repository root with Godot 4.6:

```powershell
godot --headless --path godot --log-file ./refactor-test.log --script res://tests/refactor_test.gd
```

Checks card instance isolation, initial card state, deck persistence (including missing or invalid JSON), and solo match initialization. Temporary save fixtures are created in this directory and removed after the checks. Existing player saves are only read during match initialization.

Shared helpers:
- `scripts/DeckStorage.gd`: reads and writes the existing `user://decks.json` format.
- `scripts/CardFactory.gd`: creates mutable match cards from catalog definitions.
- `scripts/CardData.gd`: holds card definitions and static lookup; callers do not need to allocate a Node.

## Priority fixes

Run `res://tests/priority_test.gd` using the same command pattern. It checks life defeat, simultaneous defeat, deck-out, post-match action rejection, hidden state, action ownership, legal/illegal blocking and mana placement, starter deck rules, and result dialog loading.

Run `res://tests/network_test.gd` to exercise real local ENet peers: redacted snapshots, forged card/phase actions, and result synchronization. Local network access is required.

Run `npm test --prefix server` for signaling server tests using local WebSockets.

Match rules: failed mandatory draws lose the match; drawing the last available card is legal. Defeat is evaluated after the action resolves, with simultaneous defeats producing a draw. Solo results allow replay; online results return to matchmaking through the lobby. Disconnection ends the match in favor of the remaining peer. Player-hosted online games still trust the host; this does not implement an independent authoritative game server.

## Impact presentation

`res://tests/effects_test.gd` checks camera-free UI shake, exact position restoration, actual first-strike hit events, effect lifetime and cleanup, overlapping banners, and scene removal during animation. Run it with the same headless command pattern. For a rendered preview, omit `--headless`, use `--rendering-method gl_compatibility`, and append `-- --capture`; this saves `tests/impact-preview.png`.

Damage and combat presentation are sent as reliable authority events to remote peers, without changing match state. The local ENet test also checks one-time delivery of hit and buff events. Match actions remain immediate; the result dialog follows a 1.05-second result banner.

## CPU tactical planning

`res://tests/ai_test.gd` checks lethal attacks, avoiding bad trades, preserving blockers against a lethal counterattack, flying/reach/first strike, combined blocks, finishing damage, targeted removal, mana and discard selection, spell timing, defensive combat tricks, hidden-information independence, and non-mutating search. Fifty seeded combats compare predicted survival with the actual combat resolver. An 8-versus-8 board checks bounded planning time.

`res://tests/ai_simulation_test.gd` plays four seeded random-deck matches through the real rules and checks that every CPU action advances state and that every match finishes. Audio is disabled in these strategy tests. Run both with the same headless command pattern above.

The planner is in `scripts/AIPlanner.gd`, separate from `GameManager.gd`'s execution and pacing. It re-evaluates after each card, uses bounded beam search for blocks and a bounded set of attack plans, and estimates the next public counterattack. It never inspects the opponent's hand contents or deck order. It is a tactical heuristic, not an exhaustive game-tree search; random effects and future draws are not predicted.

## Keyword help and state feedback

`res://tests/keyword_test.gd` verifies descriptions for every catalog ability, haste timing, summoning sickness versus blocking, vigilance, flying/reach, berserk refresh and removal, first-strike suppression of self-destruction, defensive self-destruction, upright state badges, and shared help in battle and deck construction. Append `-- --capture` in a rendered run to save `keyword-preview.png` and `keyword-glossary.png`.

`CardKeywords.gd` is the shared source of short descriptions, detailed rules, status messages and legal flying/reach blocks. `AbilityHelp.gd` installs the scrollable glossary (button or F1) and formats the inspection panel. Card inspection renders above combat effects so the explanation remains readable.
