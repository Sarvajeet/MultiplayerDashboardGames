# Tabletop

**The table goes on the TV. Your hand stays on your phone.**

Tabletop is a shared-screen multiplayer platform for party, card and board games.
The TV or tablet is the public table; each player's phone is a private controller.
The product is built around one reusable platform and game-family engines, not a
separate application or rules engine for every title.

## Current implementation

The `shared-game-engine` branch now contains:

| Path | Purpose |
|---|---|
| `ARCHITECTURE.md` | Product and technical architecture |
| `docs/GAME_FAMILIES.md` | Reuse strategy and game-family roadmap |
| `packages/tt_engine` | Shared game contracts, deterministic RNG, card/deck/hand/pile primitives, table sessions, authoritative actions, event privacy routing, boards, tokens and dice |
| `packages/tt_shedding` | Reusable shedding-family engine, UNO-style and classic-eights deck recipes, versioned wire codec |
| `packages/tt_trick_taking` | Shared trick-taking engine, Call Break/Spades/Hearts presets, scoring/match coordinator and versioned wire codec |
| `packages/tt_transport` | Binary WebSocket host/client transport with frame limits and TLS certificate validation |
| `packages/tt_protocol` | Versioned Protocol Buffers, TLS-first table host, pairing, seat authentication, session hub and privacy-filtered snapshots |
| `packages/tt_catalogue` | Unified title catalogue, player-count filters, validated options and typed launch factories |
| `apps/tabletop_flutter` | Responsive game lobby, secure host setup, QR seat invites, public host boards and private phone controllers |

### Networked game slices

Both game families use the same host/session/protocol infrastructure.

- **Shedding:** Colour Clash and Eight Switch use one shedding engine. The phone controller renders the private hand, legal plays, wild-colour selection, draw and pass actions.
- **Trick-taking:** Call Break, Spades and Hearts use one trick-taking engine. The phone controller supports bidding, Hearts passing, follow-suit card play and the live trick. The host displays the public table, carries cumulative scores between rounds, preserves Spades bags, rotates Hearts passing, and ends the match at the title's round/score limit.
- **Hosting:** The lobby's table-display route starts an authoritative session, binds a TLS-first WebSocket host, issues a one-time invite for each seat and shows a live public board.
- **Pairing:** Each invite contains the host address and the SHA-256 fingerprint of its TLS certificate. The phone verifies the certificate against the invite before the Challenge/Hello/Welcome HMAC pairing handshake. A seat invite is single-use and expires after five minutes.

This is a working implementation slice, not a production-ready service. The current host is designed for devices on the same local Wi-Fi network. Checkpoint foundations are now available: table metadata and authoritative game state/RNG can be exported and restored with a title-provided state codec; the pairing registry can export/restore unused invite tickets and hashed resume-token records; and `ProtocolTableHost` can bind against that restored registry. The trick-taking family now has a versioned private state/match/score codec. The Flutter host periodically checkpoints changed state to the app-private support directory, encrypting each file with AES-256-GCM and a key held by Flutter secure storage (Android Keystore/iOS Keychain). The host screen can restore a saved table when the same TLS certificate/key is supplied; the saved port, game/RNG state, match totals and pairing registry are restored. Each phone saves its rotating resume token and pinned host identity in platform secure storage, then reconnects from **Reconnect saved seat** without rescanning its QR. The one-second checkpoint poll leaves a small crash window between an action and its next save, and the shedding family still needs its state codec. Pairing checkpoints contain unused invite secrets and are encrypted at rest; in-flight challenges are discarded on restore. Cloud relay and automated certificate provisioning remain future work. Call Break, Spades and Hearts carry cumulative match scores across rounds inside one hosted table; Spades bags persist and Hearts passing rotates by round. Cross-device testing on a real TV/tablet and phones is still required.

## Secure local host setup

The host device and player phones must be on the same Wi-Fi network.

1. Create a TLS certificate and private key on the host device. For example, with OpenSSL:

   ```sh
   openssl req -x509 -newkey rsa:2048 -keyout tabletop-host.key -out tabletop-host.crt -days 365 -nodes -subj "/CN=tabletop-host"
   ```

2. In the Tabletop lobby, choose a title, set the player count and open the table display.
3. Paste the contents of `tabletop-host.crt` and `tabletop-host.key` into the host setup screen, then start the secure table.
4. Give each player the QR invite for their own seat. Each invite contains a one-use pairing credential and the certificate fingerprint; the private key is never included in the invite.
5. On each phone, open the controller screen and tap **Scan seat QR**. The scanner validates the ticket, secure host URL and TLS certificate fingerprint, then fills the connection form. Manual payload paste remains available for testing.

Treat invite QR codes as credentials. Do not post them publicly or include them in logs. Use **Refresh all seat QR codes** to issue a fresh five-minute invite set without restarting the game. Earlier unused tickets remain valid until their original expiry.

## Shared-engine principle

A new title should normally be a small game definition or a configuration of
an existing family engine. The shared platform owns:

- Table sessions, seats, readiness, connection state and host-controlled start.
- Host-authoritative actions, monotonic state versions and stale-action rejection.
- Sequential, simultaneous and reaction-window stages.
- Public, board-only and seat-private event audiences and view projection.
- Deterministic randomness, replay hooks, bots and scoring infrastructure.
- Reusable card, deck, hand, pile, dice, token, board and timer primitives.
- Networking, pairing, reconnect and lobby flows.

Game families own reusable mechanics such as shedding, trick-taking, rummy,
drafting, social deduction and clue/party workflows. Individual games provide
their configuration, rule differences, scoring and presentation.

## First implemented slices

- `tt_engine`: game contract, deterministic RNG, immutable card/deck/hand/pile
  containers, grid/hex/track boards, tokens, dice, lobby seats, versioned
  authoritative sessions and privacy-aware event routing.
- `tt_shedding`: one shedding engine with pluggable deck definitions. Colour
  Clash and Eight Switch are configurations of that same engine. Its wire codec
  separates public snapshots, seat-private hands, stages, events and commands.
- `tt_trick_taking`: one configurable engine for dealing, bidding, follow-suit
  legality, trump resolution, trick counts, Hearts card passing and captured
  penalty cards. It includes contract-bid, individual/team Spades bag and nil
  scoring, Hearts penalty scoring, and a multi-round title coordinator. Call
  Break, Spades and Hearts presets compose the same engine. Its wire codec
  keeps unplayed hands out of public snapshots.
- `tt_catalogue`: one lobby-facing directory for built-in titles. It filters by
  player count, family and tags, validates title options, and returns typed
  launch objects backed by the existing family engines.
- `tt_transport`: binary WebSocket host/client connections with bounded
  frames and a certificate-validation hook for pinned TLS connections.
- `tt_protocol`: versioned Protocol Buffers schema and Dart wire codec, typed
  peer, public/private snapshot projector, board/controller session gateway,
  multiplayer fanout hub, one-use pairing tickets, HMAC challenge handshake,
  rotating resume tokens, TLS-first pairing server and integrated table-host
  assembly.
- `apps/tabletop_flutter`: catalogue-driven lobby, host setup flows for both
  card-game families, seat-specific QR invites, live public host boards and
  private phone-controller renderers.

## Development

All six core packages are Dart packages and have no Flutter dependency.

```sh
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

Run the Flutter shell separately:

```sh
cd apps/tabletop_flutter
flutter pub get
flutter analyze
flutter test
flutter run
```

GitHub Actions runs Dart package checks and Flutter analysis/widget tests on
changes to their respective source paths.

The host must provide a cryptographically secure seed to `SeededRng`. The RNG
is deterministic for reproducible game logic and testing; it is not a
cryptographic random-number generator.

## Build sequence

1. Continue hardening the shared contracts, session lifecycle and privacy model.
2. Test secure host/controller pairing across real devices on a local network.
3. Improve the host invite refresh, reconnect and seat-recovery experience.
4. Test multi-round match progression and score persistence across reconnects on real devices.
5. Add shared party/clue mechanics and build original party titles on those engines.
6. Add a game-agnostic cloud relay and durable reconnect/session-token storage.
7. Expand the catalogue with new configurations before introducing new family
   engines.

## Naming and IP

Use original game names, art, prompts and rules text. Established games may
inspire mechanics, but do not copy protected branding, artwork or rulebook text.
