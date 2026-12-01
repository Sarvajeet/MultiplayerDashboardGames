# Tabletop Flutter app

Responsive Flutter lobby and mobile controller client backed by the shared
catalogue and the versioned host protocol.

## Run

From this directory:

```sh
flutter pub get
flutter run
```

## Current app slices

- Lobby search and filters are powered by `tt_catalogue`.
- The TV/tablet board route is a visual preview shell.
- The phone controller can connect to a host using `wss://` and a one-time
  invite JSON payload containing `ticketId` and `secret`.
- Pairing follows the host Challenge/Hello/Welcome handshake and derives the
  nonce-bound HMAC-SHA256 proof from the QR invite.
- Once paired, the client receives only its authenticated seat snapshot and
  audience-filtered events. It can request a fresh snapshot and submit
  versioned opaque action bytes.

For local loopback development only, `ws://localhost` and
`ws://127.0.0.1` are accepted. Non-loopback connections must use `wss://`.
The default connector uses normal platform certificate validation. A deployed
host therefore needs a certificate trusted by the phone.

## Still to build

The network client deliberately treats game views and actions as opaque bytes.
Each game family needs a versioned codec and a Flutter renderer before the
phone can display playable cards or controls. The host also needs a QR
presentation flow and the TV/tablet board still needs a live public-session
adapter. Do not put game rules or private-state decoding in generic widgets.
