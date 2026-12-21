# Go Max: a Zcash node inside Lock it for Mac

The GO MAX button on the home screen (above Settings) or Settings › Go Max. One switch: Lock it runs its own pruned Zcash node on this
Mac, checks the chain itself, and reads it from there instead of a server.

Status: **first build, branch `go-max`, 10 Nov 2026. Not yet built or run.**
Nothing here is confirmed until the Xcode build log and the app show it.

## What was measured (Rock it pruned prototype, MacBook Air, 8–9 Nov 2026)

| | |
| --- | --- |
| Node | Zakura 1.8.5 (Zebra fork), pruned, `checkpoint_sync = false` |
| Light-wallet server | Zaino `feat/nu7` at `aaf8122` + the two Rock it patches, ephemeral |
| First sync from genesis | 13 h 29 min |
| Disk at the tip | 15.2 GB with a 10,000-block window (measured); about 22 GB after a month with 100,000 (calculated 11 Nov: 200 recent blocks averaged 73 KB, so a full window adds 7.3 GB) |
| Memory | 1.7–2.7 GB while syncing |
| Wallet test | Lock it synced through it; a new wallet received funds |

Two rules from those runs, built into the code:

1. **`checkpoint_sync = false`.** With Zakura's checkpoint fast path a pruned
   node drops its transparent address indexes. The engine asks for them on
   every sync (GetAddressUtxos), gets an error and retries forever.
2. **Sync with the smallest window (10,000 blocks), widen to 100,000 at the
   tip.** The window counts blocks, and the 2022–23 spam blocks are large: a
   100,000-block window during the first sync reached 39 GB and climbing.

3. **The wallet reads from the node only when the node has the oldest block
   the wallet still has to check** (build 5, 12 Nov 2026). The node is pruned.
   After adding or restoring a wallet the engine checks older blocks again;
   asked for a block it has dropped, the node answers "block not found"
   (measured: block 3,172,501 not found, 3,564,000 found) and the wallet stood
   still without an error. Lock it now asks the node (`getblock`) for the
   oldest block on the engine's list: if it is gone, Lock it goes back to its
   server for that stretch, says so on the Go Max page, and returns to the
   node when the list is done.
4. **A server switch that fails must not stop the wallet.** The engine stops
   syncing before it tries a new server and leaves it stopped when the server
   does not answer within 5 seconds. Lock it starts it again, keeps the old
   server in its settings (or keeps trying the one it went back to), and says so.

## The pieces

| File | What it does |
| --- | --- |
| `ZeckyLockIt/GoMax.swift` | The two settings files, the phases, the words on the page. No disk, no network; tested. |
| `ZeckyLockIt/GoMaxNode.swift` | Starts, watches and stops the two programs; widens the window at the tip; switches Lock it's server to the node and back. Reads the node over JSON-RPC on 127.0.0.1 (a plain TCP connection, not the web). |
| `ZeckyLockIt/GoMaxPage.swift` | Settings › Go Max. |
| `GoMax/Helpers.entitlements` | The two programs run inside Lock it's sandbox (app-sandbox + inherit). |
| `scripts/gomax-helpers.sh` | Copies `zakurad` and `zainod` into `GoMax/bin` (not in git) and pins their SHA-256 in `GoMax/bin.sha256`. |
| `scripts/gomax-embed.sh` | Build step: checks the pins, puts both programs in `Contents/MacOS`, signs them. Without them the app builds as before and the page says the build has no node inside. |

Everything the node stores is in Lock it's container:
`~/Library/Containers/app.zecky.lockit/Data/Library/Application Support/GoMax/`
(`zakura/`, `zaino/`, `logs/`, the two `.toml` files), left out of Time Machine.

## Private, data use, and the overview (16 Nov 2026, build 9 or 10)

- **Private by design.** The node connects out to other Zcash nodes and
  passes new blocks and transactions on to them, but accepts no incoming
  connections: the peer-to-peer port listens on 127.0.0.1. The home
  address is never announced as a Zcash node, and a laptop that sleeps,
  travels or runs on a data limit is not asked to serve others. Helping the
  network more is Rock it's job: a full node at home, always on, which can
  serve new nodes during their first sync (opening it to others by choice
  is planned there).
- **Data use.** The first sync downloads about 350 GB. "Before you start Go
  Max" says so, and warns (never blocks) when macOS reports Low Data Mode
  (`NWPath.isConstrained`) or a costly connection such as a phone's hotspot
  (`isExpensive`).
- **Data overview** on the Go Max page: Downloaded and Uploaded from
  Zakura's `zcash.net.in.bytes.total` and `zcash.net.out.bytes.total`, read
  once a minute from its metrics endpoint on 127.0.0.1. Go Max runs only
  the legacy peer-to-peer protocol (`p2p_stack = "legacy"`), and these two
  count all of its traffic. Zakura's counters restart at zero with Zakura,
  so Lock it keeps running totals. Kept on this Mac: the size of the Zakura
  and Zaino folders, every five minutes. Removed after check: Downloaded
  minus Kept, never below zero. (Zakura's `sync.block.payload.committed.bytes`
  was the first choice, but it is only in builds with the `sync-metrics`
  feature, not in ours, and only counts Zakura's own sync protocol, which
  Go Max does not use. Downloaded also holds a little non-block traffic, so
  this figure is a close estimate.)
- **Genuine node** answers on its onion address only.

## Ports, all on this Mac only

| Port | Program | |
| --- | --- | --- |
| 8232 | Zakura JSON-RPC | Lock it and Zaino read the node here, with the cookie Zakura writes at each start (`zakura/.cookie`, owner-only) |
| 8233 | Zakura peer-to-peer | listens on 127.0.0.1 only; the node connects out to its peers |
| 8137 | Zaino | Lock it's server while Go Max is up to date |
| 8234 | Zakura metrics (Prometheus text) | the byte counters for the data overview; left out of the config for a run when something else holds the port, because Zakura refuses to start without it |
| 8139 | Genuine node (when switched on) | reached from outside only through its onion service, never on the peer-to-peer port or the home IP |

Nothing accepts connections from outside this Mac. Phones (pairing) will
reach Zaino over Tor only, through an onion service with a key per phone
(see pairing.md).

If something else already answers on 8232 or 8137 (a node started by hand,
like the prototype), Go Max says so and does not start.

## First test on the Mac

1. Stop the prototype node in its Terminal windows (Ctrl-C in the Zaino window,
   then in the Zakura window), so the ports are free.
2. `scripts/gomax-helpers.sh`
3. Build and run in Xcode. The build log should end the "Go Max programs"
   step with "zakurad and zainod are in the app."
4. Settings › Go Max › switch on.

To skip the 13-hour first sync, the prototype's state can be copied into the
container before step 4 (both stopped):
`ditto ~/rockit-proto/state-full ~/Library/Containers/app.zecky.lockit/Data/Library/Application\ Support/GoMax/zakura`
The settings Go Max writes match the ones that state was made with.

## Open questions only a build can answer

- Whether a sandboxed Lock it may start the two programs from its own bundle
  as signed here. If not, `zakura.log` stays empty and Console shows a
  sandbox message.
- Whether Zakura's RPC answers the plain HTTP request in `LocalRPC`.
- How long the node takes to open a 15 GB state after an unclean stop
  (Lock it waits up to 3 minutes).

## Remote access: decisions (10 Nov 2026, owner)

1. No Tailscale and no extra app for users. Go Max stays one click.
2. Order of work: Zaino next to the pruned node first (done on this
   branch), Tor after that.
3. Tor is the way in from away. Rejected: port forwarding (shows the home
   address, router setup), a Zecky relay server (users would depend on
   Zecky), embedded WireGuard (needs an account or a coordination server).
4. Every Go Max install makes its own onion address. Tor is bundled (Arti
   preferred). The onion key is made on the first Go Max press, kept in
   Lock it's own folder across restarts, and points at the local Zaino
   port. No account, no settings.
5. On the Mac itself no Tor is needed: Lock it talks to Zaino on the same
   machine. Only the node's peer-to-peer traffic shows the home address to
   peers: the known, disclosed exception.
6. The pairing QR holds both the home-network address and the onion
   address. Lock it iPhone tries home Wi-Fi, then Tor, then public
   servers, and never switches without saying so.
7. QR pairing first: Lock it already scans QR codes for its server. Other
   wallets get the plain addresses to enter by hand, where they support
   onion addresses.
8. For Lock it iPhone: scan once at home, keep your own node from anywhere.

Open points for the build (proposed, not decided):

- Point 6 means Zaino also listens on the Mac's home-network address. The
  page and How Zecky works then must stop saying "nothing accepts
  connections from outside" and say who can connect instead.
- Arti's onion services are still marked experimental upstream. Measured
  working by hand on 9 Nov (GetLatestBlock in 3.4 s).
- An onion address alone lets anyone who learns it use the node. Tor's
  client authorization (Arti: restricted discovery) would limit it to
  paired phones; the key would travel in the same QR.

## Not in this branch yet

- Pairing a phone: home-network address, certificate, QR, Tor onion service.
- Node updates before Zakura's stop heights.
- Reproducible builds of `zakurad` and `zainod` from pinned tags (the pins
  now are local prototype builds, for testing only).
