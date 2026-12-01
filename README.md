# Tabletop

**The table goes on the TV. Your hand stays on your phone.**

Tabletop is a shared-screen multiplayer platform for party, card and board games.
The TV or tablet is the public table; each player's phone is a private controller.
The product is built around one reusable platform and game-family engines, not a
separate application or rules engine for every title.

## Repository status

The `shared-game-engine` branch contains a tested pure-Dart foundation.

| Path | Purpose |
|---|---|
| `ARCHITECTURE.md` | Product and technical architecture |
| `docs/GAME_FAMILIES.md` | Reuse strategy and game-family roadmap |
| `packages/tt_engine` | Shared contracts, deterministic RNG, card/deck/hand/pile primitives, lobby sessions, host-authoritative versioned actions, event privacy routing, grid/hex/track boards, tokens and deterministic dice |
| `packages/tt_shedding` | Configurable shedding-family engine with UNO-style and classic-eights deck recipes |
| `packages/tt_transport` | Binary WebSocket host/client transport with frame limits and optional TLS certificate validation |
| `packages/tt_protocol` | Versioned Protocol Buffers, integrated TLS-first table host, board/controller session hub, privacy-filtered fanout and challenge-based pairing/resume |
| `packages/tt_trick_taking` | Shared trick-taking engine, multi-round title coordinator, scoring and starter Call Break, Spades and Hearts presets |
| `packages/tt_catalogue` | Unified game discovery, lobby filters, validated options and typed launch factories across game families |\n| `apps/tabletop_flutter` | Responsive Flutter lobby plus TV/tablet board and phone-controller UI shells backed by the catalogue |

The WebSocket transport and versioned protocol packages are now in place.
The integrated `ProtocolTableHost` assembles the TLS-first WebSocket pairing
server and shared session hub. It issues one-time seat invites, authenticates
phone controllers, attaches them automatically, and fans accepted actions out
as audience-filtered events and refreshed snapshots. All views converge on the
same state version without exposing another seat's private data. A bounded,
table-wide idempotency cache makes retries safe across reconnects, returning
the original receipt without applying the same move twice. Pairing uses a
nonce/HMAC-SHA256 Challenge/Hello/Welcome handshake and rotating resume tokens.
The pairing registry is currently in-memory; certificate provisioning, QR UI,
relay, persistence and Flutter clients remain follow-on work.

## Shared-engine principle

A new title should normally be a small game definition or a configuration of an
existing family engine. The shared platform owns:

- Table sessions, seats, readiness, connection state and host-controlled start.
- Host-authoritative actions, monotonic state versions and stale-action rejection.
- Sequential, simultaneous and reaction-window stages.
- Public, board-only and seat-private event audiences and view projection.
- Deterministic randomness, replay hooks, bots and scoring infrastructure.
- Reusable card, deck, hand, pile, dice, token, board and timer primitives.
- Networking, reconnect and lobby flows.

Game families own reusable mechanics such as shedding, trick-taking, rummy,
drafting, social deduction and clue/party workflows. Individual games provide
their configuration, rule differences, scoring and presentation.

## First implemented slices

- `tt_engine`: game contract, deterministic RNG, immutable card/deck/hand/pile
  containers, grid/hex/track boards, tokens, dice, lobby seats, versioned
  authoritative sessions and privacy-aware event routing.
- `tt_shedding`: one shedding engine with pluggable deck definitions. Colour
  Clash and Eight Switch are two configurations of that same engine.
- `tt_trick_taking`: one configurable engine for dealing, optional private/public
  bidding, follow-suit legality, trump resolution, trick counts and captured
  Hearts cards, plus contract-bid, individual/team Spades bag and nil scoring,
  and Hearts penalty scoring. Hearts includes the two-of-clubs opening lead
  and a round-based left/right/across/hold passing cycle. Call Break,
  individual/partnership Spades and Hearts presets compose the same engine.
  `TrickTakingTitleMatch` advances Call Break, Spades and Hearts rounds,
  automatically rotates Hearts passing, and carries match totals and bags.
- `tt_catalogue`: a single lobby-facing directory for all built-in titles. It
  filters by player count, family and tags, validates title options, and
  returns typed launch objects backed by the existing family engines.
- `tt_transport`: binary WebSocket host/client connections with bounded
  frames and a certificate-validation hook for pinned TLS connections.
- `tt_protocol`: versioned Protocol Buffers schema and Dart wire codec, typed
  peer, public/private snapshot projector, board/controller session gateway
  and multiplayer fanout hub, one-use pairing tickets, HMAC challenge
  handshake, rotating resume tokens, TLS-first pairing server and integrated
  table-host assembly.

This is an engine foundation, not yet a playable networked Flutter app. See
[ARCHITECTURE.md](ARCHITECTURE.md) and
[docs/GAME_FAMILIES.md](docs/GAME_FAMILIES.md) for the boundaries and roadmap.

## Development

All six packages are Dart packages and have no Flutter dependency.

```powershell
cd packages/tt_engine
dart pub get
dart analyze
dart test

cd ../tt_shedding
dart pub get
dart analyze
dart test

cd ../tt_transport
dart pub get
dart analyze
dart test

cd ../tt_protocol
dart pub get
dart analyze
dart test

cd ../tt_trick_taking
dart pub get
dart analyze
dart test

cd ../tt_catalogue
dart pub get
dart analyze
dart test
```

GitHub Actions runs dependency resolution, analysis and tests for all six
packages on pushes to `shared-game-engine` and on pull requests.

Run the Flutter shell separately from its app directory:\n\n```sh\ncd apps/tabletop_flutter\nflutter pub get\nflutter run\n```\n\nGitHub Actions also runs Flutter analysis and widget tests when app or dependent\npackage files change.\n\nThe host must provide a cryptographically secure seed to `SeededRng`. The RNG
is deterministic for reproducible game logic and testing; it is not a
cryptographic random-number generator.

## Build sequence

1. Stabilise shared contracts, reusable primitives, session lifecycle and privacy.
2. Prove family reuse with more shedding configurations without forking the engine.
3. Add shared party/clue mechanics and build Codebreakers as the first party title.
4. Complete remaining title-specific trick-taking rules and regional variants.
5. Build the Flutter lobby, shared TV/tablet board and private phone controller
   on top of the catalogue and protocol packages.
6. Add QR/deep-link invite UI, certificate provisioning and durable session-token storage.
7. Add the game-agnostic cloud relay and reconnect snapshots.

## Naming and IP

Use original game names, art, prompts and rules text. Established games may
inspire mechanics, but do not copy protected branding, artwork or rulebook text.
