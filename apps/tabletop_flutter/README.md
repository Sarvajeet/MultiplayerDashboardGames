# Tabletop Flutter shell

A responsive Flutter app shell backed by the repository's real `tt_catalogue`.

## Run

From this directory:

```sh
flutter pub get
flutter run
```

The lobby supports catalogue search, family filtering, player-count filtering,
and typed launch validation. The table-display and phone-controller routes are
intentional UI previews. They do not claim to be connected to a live session.

## Next integration

The next client slice should add a transport adapter around
`ProtocolTableHost` / `ProtocolSessionHub` and the versioned protocol:
- TV/tablet subscribes to the public board projection.
- A phone authenticates through a one-time invite and receives only its seat
  projection and legal actions.
- Actions carry the current state version and stable action ID.
- Reconnect requests a fresh audience-filtered snapshot.

Keep game rules in the pure-Dart family packages. Do not duplicate game logic
inside Flutter widgets.
