# Tabletop

**The table goes on the TV. Your hand stays on your phone.**

Tabletop is a shared-screen multiplayer platform for party, card and board games.
The TV or tablet is the public table; each player's phone is a private controller.
The product is designed around a reusable game engine and game-family systems,
so new titles reuse the same sessions, networking, privacy, turn model, bots and
Tabletop Kit instead of becoming separate apps.

## Repository status

This repository is currently in the foundation/build-out stage. The architecture
is documented, and the first shared pure-Dart engine package is being added on
the `shared-game-engine` branch.

| Path | Purpose |
|---|---|
| `ARCHITECTURE.md` | Product and technical architecture |
| `docs/GAME_FAMILIES.md` | Reuse strategy and game-family roadmap |
| `packages/tt_engine` | Shared game contract, stages, audiences, transitions and deterministic RNG |
| `packages/tt_shedding` | Reusable shedding-family rules engine with pluggable UNO-style and classic-eights deck recipes |

The Flutter application, networking package and individual game-family
packages are planned follow-on work. They are not present in this branch yet.

## Shared-engine principle

A new title should normally be a small game definition or a configuration of an
existing family engine. The shared platform owns:

- Table sessions, seats, host authority and state versioning.
- Sequential, simultaneous and reaction-window stages.
- Public, board-only and seat-private event audiences.
- Public/private view projection and hidden-information boundaries.
- Deterministic randomness, replay hooks, bots and scoring infrastructure.
- Reusable card, deck, hand, pile, dice, token, board and timer primitives.
- Networking, reconnect and lobby flows.

Game families own reusable mechanics such as shedding, trick-taking, rummy,
drafting, social deduction and clue/party workflows. Individual games provide
their configuration, rule differences, scoring and presentation.

See [ARCHITECTURE.md](ARCHITECTURE.md) and
[docs/GAME_FAMILIES.md](docs/GAME_FAMILIES.md).

## Development

The shared engine is a pure Dart package and has no Flutter dependency.

```powershell
cd packages/tt_engine
dart pub get
dart test
dart analyze

cd ../tt_shedding
dart pub get
dart test
dart analyze
```

GitHub Actions also runs analysis and tests for both packages on branch pushes
and pull requests.

The host must provide a cryptographically secure seed to `SeededRng`. The RNG
is deterministic for reproducible game logic and testing; it is not a
cryptographic random-number generator.

## Build sequence

1. Stabilise and test the shared engine contract.
2. Extend the shedding engine with pluggable deck definitions and match predicates (initial UNO-style and classic-eights deck recipes are in place).
3. Prove family reuse by completing a second title through configuration, without forking the engine.
4. Add shared party/clue mechanics and build Codebreakers as the first party title.
5. Implement trick-taking once, then add Call Break, Hearts and Spades as variants.
6. Add the Flutter board/controller UI and shared networking/session layer.

## Naming and IP

Use original game names, art, prompts and rules text. Established games may
inspire mechanics, but do not copy protected branding, artwork or rulebook text.
