# Game Families and Shared Engine Strategy

The product is one tabletop platform with reusable game systems, not a set of
independent game apps. Every game depends on `packages/tt_engine` and plugs
into the same `GameDefinition<S, A, PublicView, PrivateView>` contract.
The host, lobby, networking, reconnect, replay, bot runner and seat management
must remain game-agnostic.

## Reuse at three levels

1. **Platform services (build once):** sessions, seats, host authority,
   versioning, event routing, privacy projection, reconnect, bots, replay,
   timers and networking.
2. **Game-family engines (build once per family):** shared rules workflows
   and data models, configured per title.
3. **Game definitions (small per title):** setup/configuration, the few rules
   that differ, scoring, art/theme and public/private view composition.

## Implemented platform foundation

The shared `tt_engine` package now provides the first game-agnostic runtime
slice:

- Immutable generic card, deck, hand and pile containers. Deck shuffling uses
  the injected deterministic RNG.
- Grid, axial-hex and linear-track board models, generic board tokens and
  deterministic polyhedral dice rolls.
- Lobby seats with stable seat/player identifiers, readiness and connection
  state.
- Host-only game start and close operations, plus a monotonic table version.
- An authoritative game-session coordinator that authenticates the player to a
  seat, rejects stale versions and delegates action legality to the selected
  game definition.
- Separate event routing for the public board, a specific player's controller
  and board-only presentation events.

The shedding package uses the shared deck primitive for initial shuffle and
discard-pile recycling. The `tt_transport` package provides binary WebSocket
host/client connections, bounded frames and a certificate-validation hook for
pinned TLS. The new `tt_protocol` package defines the versioned
`tabletop.v1.Envelope` schema, a Dart protobuf-wire codec, typed peer and
`AuthoritativeActionEndpoint`, `ProtocolSessionProjector` and
`ProtocolSessionGateway`. The endpoint binds a peer to a player identity that
must already have been authenticated by the pairing/session layer. It decodes
an `ActionRequest`, delegates to `AuthoritativeGameSession` and returns an
`ActionResult` with the authoritative version and rejection reason. The
projector builds two separate snapshot shapes: a public board view with no
private data or legal actions, and a controller view containing that seat's
private view and legal actions. It filters public, board-only and seat-private
events before the game-specific event encoder sees them. The gateway sends an
initial snapshot, applies controller actions, returns receipts and filtered
events, refreshes the snapshot, and answers heartbeat and snapshot requests. The new `ProtocolSessionHub`
owns the board/controller gateways for one table. When any controller's action
is accepted, it fans the same authoritative state version out to all connected
views. Each gateway independently filters the accepted events and builds its
own snapshot, so the actor, other controllers and the board remain synchronised
without sharing private hands. Timer- or host-driven events can use the same
hub broadcast path. `ProtocolTableHost` now assembles the pairing server and
session hub: the host binds once, creates a seat-bound invite, authenticates a
phone, and automatically attaches its gateway to the same table.

The pairing layer in `tt_protocol` now issues one-use tickets bound to a
player/seat, sends a short-lived nonce challenge, validates an HMAC-SHA256 proof,
and issues a random session token. Reconnect consumes and rotates that token;
replay, expiry, invalid proof and protocol-version mismatch are rejected. The
`ProtocolPairingHandshake` performs the Challenge/Hello/Welcome exchange and
hands the authenticated player identity to the caller so the gateway can be
created without trusting a client-supplied identity. It keeps the peer's
single inbound subscription and forwards post-authentication frames through a
separate buffered `authenticatedMessages` stream, which the gateway can consume
without changing `ProtocolPeer.messages` semantics. The handshake also closes
idle unauthenticated connections when their challenge expires.

The new `ProtocolPairingServer` wraps `WebSocketHost`, creates a protocol peer
and pairing handshake for each accepted connection, and hands the authenticated
identity plus buffered message stream to the app callback. It requires a TLS
`SecurityContext` by default; plaintext mode must be explicitly enabled for
loopback tests or trusted development. The pairing authority is an in-memory
registry and is not persisted across a host restart yet. A server or trusted
host process must use this authority (or an equivalent durable implementation)
before constructing the action endpoint; the coordinator is not a network
security boundary by itself. The protocol schema and Dart codec share protobuf
wire encoding, with unknown fields skipped for forward compatibility. Plain
`ws://` is used by loopback tests. Production clients must validate the paired
host certificate using the TLS certificate-validation hook. Certificate
provisioning, QR issuance UI, token persistence, cloud relay, durable game
snapshots and Flutter clients remain follow-on work. The table host is a Dart integration layer, not a complete Flutter
host/controller application or production deployment configuration. The
session hub shares a bounded action-idempotency cache across all peer gateways:
exact retries from a player return the original action receipt without mutating
the game again or rebroadcasting animation events. Reusing an action id with a
different base version or payload is rejected. The cache is in-memory and
bounded (512 recent requests by default); durable idempotency across a host
restart belongs with the future session/event-log persistence layer.

## Initial families

| Family engine | Shared mechanics | Games unlocked |
|---|---|---|
| Shedding | Deck/deal, hand management, match predicates, draw/discard, penalties, stacking and finish detection | sUNO-style, Crazy Eights-style, Mau-Mau-style |
| Trick-taking | Shared deal, optional private/public bidding, follow-suit, trump, trick winner, captured Hearts cards, contract scoring, individual/team Spades bags and nil bids, Hearts penalties; Call Break, individual/partnership Spades and Hearts starter presets (implemented) | Call Break, Hearts, Spades, 29, Court Piece |
| Rummy / meld | Draw/discard, sets, runs, joker rules, meld validation, deadwood scoring | Indian Rummy, Gin Rummy, Canasta-style |
| Climbing | Combination generation, beat-or-pass, round reset, finish order | President, Big Two-style |
| Drafting | Shared market, private picks, simultaneous reveal, pass direction, round scoring | Sushi-style drafting games |
| Social deduction | Hidden roles, private briefings, discussion phases, nomination, voting, resolution | Original secret-role and team-deduction games |
| Party / clue | Prompt decks, clue submission, duplicate filtering, timed guesses and team scoring | Word-clue, drawing and guessing games |

Board-game mechanics such as routes, grids, tracks, hex maps, dice and resource
economies should also be shared as Tabletop Kit primitives. A game definition
composes those primitives; it should not create its own networking or session
stack.

## First family implementation

The `packages/tt_trick_taking` package provides one shared deal and trick
engine with an optional sequential bidding phase, configurable private/public
bid visibility, follow-suit legality, trump resolution, trick counts, captured
Hearts and Queen of Spades tracking, public views and seat-private hands. It
contains reusable `ContractBidScoring`, `SpadesBidScoring`,
`SpadesPartnershipScoring` and `HeartsPenaltyScoring` strategies, including
fractional overtricks, shared team bags, nil bonuses/penalties, bag penalties
and shoot-the-moon handling. `TrickTakingTitlePreset.callBreak()`,
`.spades()`, `.spadesPartnership(teams: ...)` and `.hearts(roundNumber: ...)`
compose this same engine with starter rules and scoring. The Hearts preset
enforces the two-of-clubs opening lead, rotates passing left/right/across/hold
on the four-round cycle, and chooses the opening leader after the exchange.
The `TrickTakingTitleMatch` coordinator now advances Call Break, Spades and
Hearts across rounds, carries cumulative scores and Spades bags, applies match
limits, and selects Hearts' pass direction from the round number. These remain
starter implementations rather than complete official/rulebook versions:
regional Call Break conventions and title-specific house rules still need
completion and verification. The 52-card deal supports two to six players by
leaving any remainder cards undealt.

The new `packages/tt_catalogue` package exposes a single lobby-facing game
directory. It registers the built-in shedding and trick-taking titles, filters
by text, player count, family and tags, validates title-specific options, and
returns typed launch objects that point back to the existing family engines.
This keeps game selection separate from rules implementation and gives the
future Flutter lobby one stable discovery API.

The initial `packages/tt_shedding` package now has one shared turn engine and
two deck recipes: `UnoStyleDeck` (four colours, action cards and wilds) and
`ClassicEightsDeck` (52 cards with eights as wild suit changes). Both use the
same setup, shuffle, hand privacy, legal-action validation, draw/discard,
turn progression and winner detection code. The deck recipe is replaceable;
the rules object carries house-rule switches such as stacking and the wild
draw-four restriction.

This is the first vertical slice, not a claim that every regional shedding
variant is already complete. More specialised scoring, challenge rules and
additional deck/matching policies should be added as reusable strategies
before declaring further titles production-ready.

## Rules for adding a title

- First ask: can an existing family engine support this as configuration?
- If yes, add a configuration and a thin game definition. Do not fork the
  family engine.
- If no, identify the missing reusable mechanic and add it to the family or
  shared kit with tests.
- Keep all hidden information in authoritative state and expose it only via
  `publicView` / `privateView` and audience-scoped events.
- Keep game logic deterministic. Pass `GameRng` into every operation that
  needs randomness.
- Do not put Flutter widgets, network code, local storage, or wall-clock reads
  in game packages.

## Build sequence

1. Stabilise the core contract, deterministic RNG and privacy/event model.
2. Extend the first shedding-family implementation with pluggable deck definitions and match predicates.
3. Build a second shedding title as a family configuration, not a fork, to prove reuse.
4. Build Codebreakers as the first party/clue family, using the same platform
   session, phases, audience and scoring services.
5. Complete remaining Call Break and Hearts title-specific rules and match
   progression on top of the shared trick-taking engine.
6. Add certificate provisioning and QR/deep-link invite UI to the TLS-first pairing server.
7. Persist rotated session tokens and reconnect state, then add relay routing
   and durable game snapshots.

This sequence proves reuse early and avoids building a separate implementation
for every title.
