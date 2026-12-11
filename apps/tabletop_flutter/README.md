# Tabletop Flutter app

Responsive Flutter lobby, secure local host screens and private phone
controllers backed by the shared catalogue and versioned host protocol.

## Run

From this directory:

    flutter pub get
    flutter analyze
    flutter test
    flutter run

## Supported networked game families

- **Shedding:** Colour Clash and Eight Switch share the shedding engine. The
  phone controller renders private hands, legal plays, wild-colour selection,
  draw and pass actions.
- **Trick-taking:** Call Break, Spades and Hearts share the trick-taking engine.
  The controller supports bidding, Hearts passing, follow-suit play and live
  trick state. The host carries match totals across rounds; Spades bags persist,
  Hearts passing rotates left/right/across/hold, and each title ends at its
  configured match limit.
- **Hosting:** Choose the table-display route to start an authoritative session,
  open the TLS-first WebSocket host and display the public board.
- **Pairing:** Each seat has an individual one-use QR invite. On the phone tap
  **Scan seat QR**. The scanner validates the invite, fills the secure host
  address and certificate pin, and then performs the Challenge/Hello/Welcome
  HMAC pairing handshake. After Welcome, the phone stores its rotating resume
  token, seat and TLS pin in platform secure storage. Use **Reconnect saved
  seat** after a host restart; the token rotates again on successful resume.
  **Forget saved seat** removes the credential from this phone.
- **Round progression:** After a trick-taking round ends, the host shows the
  round score and cumulative match totals. Use **Start round N** to continue.
  The same table, seat identities, paired phones and protocol session remain
  active. Phones receive the next deal in a fresh snapshot without reconnecting.

## Local TLS host setup

The host device and all player phones must be on the same Wi-Fi network.

Create a certificate and private key on the host device:

    openssl req -x509 -newkey rsa:2048 -keyout tabletop-host.key -out tabletop-host.crt -days 365 -nodes -subj "/CN=tabletop-host"

Paste the certificate and private key PEM blocks into the host setup screen.
The private key stays on the host and is not included in any invite. The QR
payload includes the wss:// address, one-use seat ticket and SHA-256
certificate fingerprint. The phone validates the pinned certificate before
pairing.

Treat QR invite payloads as credentials. Do not share them publicly or write
them to logs. Use **Refresh all seat QR codes** to issue new five-minute tickets
without restarting the current round or match.

## Security and platform notes

The host must provide a certificate trusted by the invite's fingerprint pin.
Non-loopback controller connections require wss://; insecure WebSocket is
allowed only for localhost and 127.0.0.1 development.

The Flutter project includes an in-app camera scanner. Android camera
permission is handled by the scanner plugin. An iOS build also needs the camera
usage description in the native Info.plist.

The host remains local-network oriented. Both game families now have versioned
private checkpoints: shedding saves every hand and pile; trick-taking saves the
round, cumulative match totals, Spades bags and Hearts pass state. The live host
screens poll the authoritative state every second and save changed versions
through `FileTabletopCheckpointStore`, which uses AES-256-GCM and a key held by
Flutter secure storage. Checkpoints live under the app-private support
directory. Use **Restore saved table** with the same TLS certificate/private
key to rebind the saved table, port and pairing registry; paired phones can
resume with their rotating tokens. Phones retain these tokens in Android
Keystore/iOS Keychain through Flutter secure storage and expose a **Reconnect
saved seat** action. The host's pairing revision is part of the checkpoint
trigger, so a fresh or rotated token is saved even when the board state did not
change. There is a small crash window of up to roughly one polling interval
after an action or pairing change. Pairing checkpoints contain unused invite
secrets and are encrypted at rest; any handshake challenge in progress is
invalidated by restore. Cloud relay remains future work.


## Saved table dashboard

The host setup screen includes a **Saved tables** panel for the selected game.
It lists encrypted checkpoints stored on the current device, supports custom
display names, and can resume a selected table or delete its local recovery
data. The default name is derived from the game and table id. Deleting a saved
table removes its checkpoint and any interrupted-write backup files. Renaming
changes only the encrypted checkpoint metadata; it does not alter the table id,
seat assignments, game state or pairing credentials.
